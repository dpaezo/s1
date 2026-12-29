public with sharing class ReturnRequestRmaSimulationService {
    public class LegacyRouteException extends Exception {}

    public class RequestEnvelope {
        public String orderNumber;
        public String correlationId;
        public List<RequestLine> lines = new List<RequestLine>();
    }

    public class RequestLine {
        public String sourceOrderLineId;
        public String erpLineNumber;
        public Decimal approvedQuantity;
        public String erpReasonCode;
    }

    public class Plan {
        public RequestEnvelope envelope;
        public List<Return_Request_Line__c> instructionUpdates = new List<Return_Request_Line__c>();
        public String instructionSummary;
    }

    public class SimulatedResponse {
        public String requestStatus;
        public String processingState;
        public String failureType;
        public String failureDetail;
        public String rmaNumber;
        public String instructionSummary;
        public Boolean preserveDuplicateGuard;
    }

    public static Plan buildPlan(
        Return_Request__c requestRecord,
        List<Return_Request_Line__c> requestLines
    ) {
        if (requestRecord == null || requestRecord.Approval_Status__c != 'Approved') {
            throw new AuraHandledException(Label.Return_Rma_Simulation_Not_Approved);
        }
        if (requestRecord.Status__c != 'Requested' &&
            requestRecord.Status__c != 'RMA Submission Failed' &&
            requestRecord.Status__c != 'Reconciliation Required') {
            throw new AuraHandledException(Label.Return_Rma_Simulation_Error);
        }
        if (requestRecord.Order__c == null || requestRecord.Order__r == null ||
            String.isBlank(requestRecord.Order__r.OrderNumber) ||
            String.isBlank(requestRecord.Submission_Correlation_Id__c) ||
            requestLines == null || requestLines.isEmpty()) {
            throw new AuraHandledException(Label.Return_Rma_Simulation_Error);
        }

        Map<String, String> reasonMappings = getReasonMappings();
        Set<Id> sourceLineIds = new Set<Id>();
        for (Return_Request_Line__c requestLine : requestLines) {
            if (requestLine != null && requestLine.Source_Order_Item__c != null) {
                sourceLineIds.add(requestLine.Source_Order_Item__c);
            }
        }
        Map<Id, OrderItem> sourceLinesById = new Map<Id, OrderItem>([
            SELECT Id, OrderId
            FROM OrderItem
            WHERE Id IN :sourceLineIds
            WITH SYSTEM_MODE
        ]);

        Plan plan = new Plan();
        plan.envelope = new RequestEnvelope();
        plan.envelope.orderNumber = requestRecord.Order__r.OrderNumber;
        plan.envelope.correlationId = requestRecord.Submission_Correlation_Id__c;
        List<String> instructionTexts = new List<String>();
        Set<Id> seenSourceLineIds = new Set<Id>();

        for (Return_Request_Line__c requestLine : requestLines) {
            if (requestLine == null || requestLine.Source_Order_Item__c == null) {
                throw new AuraHandledException(Label.Return_Rma_Simulation_Error);
            }
            OrderItem sourceOrderLine = sourceLinesById.get(requestLine.Source_Order_Item__c);
            if (sourceOrderLine == null || sourceOrderLine.OrderId != requestRecord.Order__c ||
                seenSourceLineIds.contains(requestLine.Source_Order_Item__c) ||
                String.isBlank(requestLine.ERP_Line_Number__c) ||
                requestLine.Approved_Quantity__c == null || requestLine.Approved_Quantity__c <= 0 ||
                requestLine.Requested_Quantity__c == null ||
                requestLine.Approved_Quantity__c > requestLine.Requested_Quantity__c) {
                throw new AuraHandledException(Label.Return_Rma_Simulation_Error);
            }
            seenSourceLineIds.add(requestLine.Source_Order_Item__c);

            String reasonKey = normalize(requestLine.Approved_Reason_Code__c);
            String mappedReason = reasonMappings.get(reasonKey);
            if (String.isBlank(reasonKey) || String.isBlank(mappedReason)) {
                throw new AuraHandledException(Label.Return_Rma_Simulation_Error);
            }

            RequestLine envelopeLine = new RequestLine();
            envelopeLine.sourceOrderLineId = String.valueOf(requestLine.Source_Order_Item__c);
            envelopeLine.erpLineNumber = requestLine.ERP_Line_Number__c.trim();
            envelopeLine.approvedQuantity = requestLine.Approved_Quantity__c;
            envelopeLine.erpReasonCode = mappedReason;
            plan.envelope.lines.add(envelopeLine);

            String instructionText;
            if (requestLine.Return_Route_Code__c == 'HAZMAT_HOME_BRANCH_DROPOFF') {
                if (String.isBlank(requestLine.Return_Route_Destination__c)) {
                    throw new LegacyRouteException(Label.Return_Rma_Simulation_Failure_Legacy_Route);
                }
                instructionText = String.format(
                    Label.Return_Rma_Simulation_Approved_Instruction,
                    new List<String>{ requestLine.Return_Route_Destination__c }
                );
            } else if (requestLine.Return_Route_Code__c == 'CARRIER_LABEL_PENDING') {
                instructionText = Label.Return_Rma_Simulation_Label_Pending;
            } else {
                throw new LegacyRouteException(Label.Return_Rma_Simulation_Failure_Legacy_Route);
            }

            requestLine.Return_Instruction__c = instructionText;
            plan.instructionUpdates.add(requestLine);
            instructionTexts.add(instructionText);
        }
        plan.instructionSummary = String.join(instructionTexts, '\n');
        return plan;
    }

    public static SimulatedResponse simulate(String outcomeCode, String requestNumber, Plan plan) {
        SimulatedResponse response = new SimulatedResponse();
        response.preserveDuplicateGuard = true;
        if (outcomeCode == 'SUCCESS') {
            if (String.isBlank(requestNumber) || plan == null || String.isBlank(plan.instructionSummary)) {
                throw new AuraHandledException(Label.Return_Rma_Simulation_Error);
            }
            response.requestStatus = 'RMA Issued';
            response.processingState = 'RMA Issued';
            response.rmaNumber = 'SIM-RMA-' + requestNumber;
            if (String.isBlank(response.rmaNumber)) {
                throw new AuraHandledException(Label.Return_Rma_Simulation_Error);
            }
            response.instructionSummary = plan.instructionSummary;
            response.preserveDuplicateGuard = false;
        } else if (outcomeCode == 'VALIDATION_ERROR') {
            response.requestStatus = 'RMA Submission Failed';
            response.processingState = 'Validation Failed';
            response.failureType = 'Validation';
            response.failureDetail = Label.Return_Rma_Simulation_Failure_Validation_Detail;
        } else if (outcomeCode == 'TRANSPORT_FAILURE') {
            response.requestStatus = 'RMA Submission Failed';
            response.processingState = 'Transport Failed';
            response.failureType = 'Transport';
            response.failureDetail = Label.Return_Rma_Simulation_Failure_Transport_Detail;
        } else if (outcomeCode == 'TIMEOUT') {
            response.requestStatus = 'Reconciliation Required';
            response.processingState = 'Reconciliation Required';
            response.failureType = 'Timeout';
            response.failureDetail = Label.Return_Rma_Simulation_Failure_Timeout_Detail;
        } else {
            throw new AuraHandledException(Label.Return_Rma_Simulation_Error);
        }
        return response;
    }

    public static Map<String, String> getReasonMappings() {
        Map<String, String> reasonMappings = new Map<String, String>();
        Set<String> duplicateKeys = new Set<String>();
        for (RMA_Reason_Code_Map__mdt mapping : RMA_Reason_Code_Map__mdt.getAll().values()) {
            if (mapping.Active__c != true) {
                continue;
            }
            String sourceCode = normalize(mapping.Salesforce_Reason_Code__c);
            String simulationCode = String.isBlank(mapping.Simulation_ERP_Reason_Code__c)
                ? null
                : mapping.Simulation_ERP_Reason_Code__c.trim();
            if (String.isBlank(sourceCode) || String.isBlank(simulationCode)) {
                continue;
            }
            if (reasonMappings.containsKey(sourceCode)) {
                duplicateKeys.add(sourceCode);
            } else {
                reasonMappings.put(sourceCode, simulationCode);
            }
        }
        for (String duplicateKey : duplicateKeys) {
            reasonMappings.remove(duplicateKey);
        }
        return reasonMappings;
    }

    private static String normalize(String value) {
        return String.isBlank(value) ? null : value.trim().toUpperCase();
    }
}
