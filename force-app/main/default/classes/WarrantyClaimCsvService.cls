public with sharing class WarrantyClaimCsvService {
    private static final Set<String> ALLOWED_COLUMN_KEYS = new Set<String>{
        'CASE_NUMBER',
        'MANUFACTURER',
        'MODEL',
        'SERIAL_NUMBER',
        'PURCHASE_DATE',
        'IN_SERVICE_DATE',
        'PROBLEM_DETAILS',
        'ORDER_NUMBER',
        'ORDER_ITEM_NUMBER'
    };

    public interface StaffPermissionProvider {
        Boolean canPrepareCsv();
    }

    private class CustomPermissionProvider implements StaffPermissionProvider {
        public Boolean canPrepareCsv() {
            return FeatureManagement.checkPermission('Prepare_Warranty_Claim_Csv');
        }
    }

    @TestVisible
    private static StaffPermissionProvider staffPermissionProvider = new CustomPermissionProvider();

    @TestVisible
    private static void setStaffPermissionProvider(StaffPermissionProvider provider) {
        staffPermissionProvider = provider == null ? new CustomPermissionProvider() : provider;
    }

    @AuraEnabled
    public static WarrantyClaimExportResult prepareCsv(Id caseId) {
        if (staffPermissionProvider == null || !staffPermissionProvider.canPrepareCsv()) {
            throw handled(Label.Warranty_Claim_Csv_Access_Denied);
        }
        if (caseId == null) {
            throw handled(Label.Warranty_Claim_Csv_Case_Required);
        }

        List<Case> claims;
        try {
            claims = [
                SELECT Id, CaseNumber, Warranty_Manufacturer__c, Warranty_Model__c,
                    Warranty_Serial_Number__c, Warranty_Purchase_Date__c,
                    Warranty_In_Service_Date__c, Warranty_Problem_Details__c,
                    Warranty_Order_Number__c, Warranty_Order_Item_Number__c
                FROM Case
                WHERE Id = :caseId
                WITH USER_MODE
                LIMIT 1
            ];
        } catch (Exception inaccessibleCase) {
            throw handled(Label.Warranty_Claim_Csv_Case_Unavailable);
        }
        if (claims.isEmpty()) {
            throw handled(Label.Warranty_Claim_Csv_Case_Unavailable);
        }
        Case claim = claims[0];
        // Warranty_Submission_Key__c is the source-workflow marker. This with-sharing service never assumes or writes a Case.Type picklist value.
        List<Case> markers = [
            SELECT Warranty_Submission_Key__c
            FROM Case
            WHERE Id = :caseId
            WITH SYSTEM_MODE
            LIMIT 1
        ];
        if (markers.isEmpty() || String.isBlank(markers[0].Warranty_Submission_Key__c)) {
            throw handled(Label.Warranty_Claim_Csv_Case_Unavailable);
        }
        Warranty_Manufacturer_Config__mdt config = String.isBlank(claim.Warranty_Manufacturer__c)
            ? null
            : Warranty_Manufacturer_Config__mdt.getAll().get(claim.Warranty_Manufacturer__c);
        if (config == null || config.Enabled__c != true) {
            throw handled(Label.Warranty_Claim_Csv_Manufacturer_Unavailable);
        }

        String csvContent = buildCsv(claim, config);
        try {
            Database.update(new Case(
                Id = claim.Id,
                Warranty_Csv_Prepared_At__c = System.now(),
                Warranty_Csv_Prepared_By__c = UserInfo.getUserId()
            ), AccessLevel.SYSTEM_MODE);
        } catch (Exception auditFailure) {
            throw handled(Label.Warranty_Claim_Csv_Audit_Failed);
        }
        WarrantyClaimExportResult result = new WarrantyClaimExportResult();
        result.fileName = Label.Warranty_Claim_Csv_Filename_Prefix + claim.CaseNumber + '.csv';
        result.csvContent = csvContent;
        return result;
    }

    @TestVisible
    private static String buildCsv(Case claim, Warranty_Manufacturer_Config__mdt config) {
        List<String> headers = String.isBlank(config.Csv_Headers__c)
            ? new List<String>()
            : config.Csv_Headers__c.split('\\|');
        List<String> columnKeys = String.isBlank(config.Csv_Field_Keys__c)
            ? new List<String>()
            : config.Csv_Field_Keys__c.split('\\|');
        List<String> requiredKeys = String.isBlank(config.Csv_Required_Field_Keys__c)
            ? new List<String>()
            : config.Csv_Required_Field_Keys__c.split('\\|');
        if (headers.isEmpty() || headers.size() != columnKeys.size() || requiredKeys.isEmpty()) {
            throw handled(Label.Warranty_Claim_Csv_Config_Invalid);
        }

        Map<String, String> valueByKey = new Map<String, String>{
            'CASE_NUMBER' => claim.CaseNumber,
            'MANUFACTURER' => config.MasterLabel,
            'MODEL' => claim.Warranty_Model__c,
            'SERIAL_NUMBER' => claim.Warranty_Serial_Number__c,
            'PURCHASE_DATE' => claim.Warranty_Purchase_Date__c == null
                ? null : String.valueOf(claim.Warranty_Purchase_Date__c),
            'IN_SERVICE_DATE' => claim.Warranty_In_Service_Date__c == null
                ? null : String.valueOf(claim.Warranty_In_Service_Date__c),
            'PROBLEM_DETAILS' => claim.Warranty_Problem_Details__c,
            'ORDER_NUMBER' => claim.Warranty_Order_Number__c,
            'ORDER_ITEM_NUMBER' => claim.Warranty_Order_Item_Number__c
        };
        Map<String, String> headerByKey = new Map<String, String>();
        List<String> values = new List<String>();
        for (Integer index = 0; index < columnKeys.size(); index++) {
            String columnKey = columnKeys[index];
            if (!ALLOWED_COLUMN_KEYS.contains(columnKey) || !valueByKey.containsKey(columnKey)
                || String.isBlank(headers[index]) || headerByKey.containsKey(columnKey)) {
                throw handled(Label.Warranty_Claim_Csv_Config_Invalid);
            }
            headerByKey.put(columnKey, headers[index]);
            values.add(valueByKey.get(columnKey));
        }

        List<String> missingHeaders = new List<String>();
        for (String requiredKey : requiredKeys) {
            if (!ALLOWED_COLUMN_KEYS.contains(requiredKey) || !headerByKey.containsKey(requiredKey)) {
                throw handled(Label.Warranty_Claim_Csv_Config_Invalid);
            }
            if (String.isBlank(valueByKey.get(requiredKey))) {
                missingHeaders.add(headerByKey.get(requiredKey));
            }
        }
        if (!missingHeaders.isEmpty()) {
            throw handled(Label.Warranty_Claim_Csv_Missing_Fields.replace(
                '{0}', String.join(missingHeaders, ', ')
            ));
        }

        List<String> csvRows = new List<String>{ joinEscaped(headers) };
        csvRows.add(joinEscaped(values));
        return String.join(csvRows, '\r\n');
    }

    private static String joinEscaped(List<String> values) {
        List<String> escaped = new List<String>();
        for (String value : values) {
            escaped.add(escapeCsvValue(value));
        }
        return String.join(escaped, ',');
    }

    private static String escapeCsvValue(String value) {
        String safeValue = value == null ? '' : value;
        String trimmed = safeValue.trim();
        if (!String.isBlank(trimmed) && '=+-@'.contains(trimmed.substring(0, 1))) {
            safeValue = '\'' + safeValue;
        }
        return '"' + safeValue.replace('"', '""') + '"';
    }

    private static AuraHandledException handled(String message) {
        AuraHandledException error = new AuraHandledException(message);
        error.setMessage(message);
        return error;
    }
}
