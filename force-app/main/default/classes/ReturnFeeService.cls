public inherited sharing class ReturnFeeService {
    public static final Decimal STANDARD_RATE_PERCENT = 15;
    public static final Integer SOURCE_FRESHNESS_DAYS = 7;
    private static final Integer MAX_CLOCK_SKEW_MINUTES = 5;
    // Approved Pinewick-error categories from the workshop, represented by their exact human-readable labels in this Dev simulation.
    // Do not treat these simulation values as verified ERP wire-code identifiers.
    private static final List<String> SUPPORTED_REASON_CODES = new List<String>{
        'WRONG ITEM SHIPPED',
        'DAMAGED IN TRANSIT'
    };

    public class FeeResult {
        @AuraEnabled public Decimal feeRate { get; set; }
        @AuraEnabled public Decimal feeBasis { get; set; }
        @AuraEnabled public Decimal feeAmount { get; set; }
        @AuraEnabled public String feeOutcome { get; set; }
        @AuraEnabled public String feeOutcomeLabel { get; set; }
        @AuraEnabled public Boolean feeResolved { get; set; }
        @AuraEnabled public Datetime calculatedAt { get; set; }
        @AuraEnabled public String reasonCode { get; set; }
    }

    public class ReasonOption {
        @AuraEnabled public String value { get; set; }
        @AuraEnabled public String label { get; set; }
        @AuraEnabled public Boolean waivesFee { get; set; }
    }

    public static FeeResult calculate(
        Decimal contractualRate,
        String sourceStatus,
        Datetime sourceLastSyncedAt,
        Decimal lineExtendedAmount,
        String reasonCode,
        Boolean warrantyRouted,
        Datetime calculationTime
    ) {
        return calculateWithMappings(
            contractualRate,
            sourceStatus,
            sourceLastSyncedAt,
            lineExtendedAmount,
            reasonCode,
            warrantyRouted,
            calculationTime,
            configuredReasonFlags()
        );
    }

    @TestVisible
    private static FeeResult calculateWithMappings(
        Decimal contractualRate,
        String sourceStatus,
        Datetime sourceLastSyncedAt,
        Decimal lineExtendedAmount,
        String reasonCode,
        Boolean warrantyRouted,
        Datetime calculationTime,
        Map<String, Boolean> reasonMappings
    ) {
        Datetime evaluatedAt = calculationTime == null ? Datetime.now() : calculationTime;
        FeeResult result = new FeeResult();
        result.feeBasis = lineExtendedAmount;
        result.reasonCode = normalize(reasonCode);
        result.calculatedAt = evaluatedAt;

        if (warrantyRouted == true) {
            result.feeRate = 0;
            result.feeAmount = 0;
            result.feeOutcome = 'EXCLUDED_WARRANTY';
            result.feeOutcomeLabel = Label.Return_Fee_Warranty_Excluded;
            result.feeResolved = true;
            return result;
        }

        if (lineExtendedAmount == null || lineExtendedAmount < 0) {
            return unresolved(result);
        }

        if (!String.isBlank(result.reasonCode)) {
            if (reasonMappings == null
                || !reasonMappings.containsKey(result.reasonCode)
                || reasonMappings.get(result.reasonCode) == null) {
                return unresolved(result);
            }
            if (reasonMappings.get(result.reasonCode) == true) {
                result.feeRate = 0;
                result.feeAmount = 0;
                result.feeOutcome = 'WAIVED';
                result.feeOutcomeLabel = Label.Return_Fee_Waived;
                result.feeResolved = true;
                return result;
            }
        }

        String normalizedStatus = normalize(sourceStatus);
        if (normalizedStatus != 'VALID'
            || sourceLastSyncedAt == null
            || sourceLastSyncedAt > evaluatedAt.addMinutes(MAX_CLOCK_SKEW_MINUTES)
            || sourceLastSyncedAt.addDays(SOURCE_FRESHNESS_DAYS) < evaluatedAt) {
            return unresolved(result);
        }

        Decimal rateToApply = contractualRate == null ? STANDARD_RATE_PERCENT : contractualRate;
        if (rateToApply < 0 || rateToApply > 100) {
            return unresolved(result);
        }

        result.feeRate = rateToApply;
        result.feeAmount = (lineExtendedAmount * rateToApply / 100).setScale(2, RoundingMode.HALF_UP);
        result.feeOutcome = rateToApply == 0 ? 'CONTRACT_ZERO' : 'CHARGED';
        result.feeOutcomeLabel = rateToApply == 0
            ? Label.Return_Fee_Contract_Zero
            : Label.Return_Fee_Charged;
        result.feeResolved = true;
        return result;
    }

    public static List<ReasonOption> getReasonOptions() {
        Map<String, Boolean> mappings = configuredReasonFlags();
        List<ReasonOption> options = new List<ReasonOption>();
        for (String reasonCode : SUPPORTED_REASON_CODES) {
            if (!mappings.containsKey(reasonCode) || mappings.get(reasonCode) == null) {
                continue;
            }
            ReasonOption option = new ReasonOption();
            option.value = reasonCode;
            option.label = labelForReason(reasonCode);
            option.waivesFee = mappings.get(reasonCode);
            options.add(option);
        }
        return options;
    }

    public static Boolean isKnownReason(String reasonCode) {
        String normalizedReason = normalize(reasonCode);
        Map<String, Boolean> mappings = configuredReasonFlags();
        return SUPPORTED_REASON_CODES.contains(normalizedReason)
            && mappings.containsKey(normalizedReason)
            && mappings.get(normalizedReason) != null;
    }

    private static Map<String, Boolean> configuredReasonFlags() {
        Map<String, Boolean> result = new Map<String, Boolean>();
        for (Restocking_Fee_Waiver_Reason__mdt mapping : Restocking_Fee_Waiver_Reason__mdt.getAll().values()) {
            if (mapping == null || String.isBlank(mapping.Reason_Code__c)) {
                continue;
            }
            String reasonCode = normalize(mapping.Reason_Code__c);
            if (!result.containsKey(reasonCode)) {
                result.put(reasonCode, mapping.Fee_Free__c);
            } else if (result.get(reasonCode) != mapping.Fee_Free__c) {
                result.put(reasonCode, null);
            }
        }
        return result;
    }

    private static String labelForReason(String reasonCode) {
        if (reasonCode == 'WRONG ITEM SHIPPED') {
            return Label.Return_Fee_Reason_Wrong_Item_Shipped;
        }
        if (reasonCode == 'DAMAGED IN TRANSIT') {
            return Label.Return_Fee_Reason_Damaged_In_Transit;
        }
        return Label.Return_Fee_Reason_Label;
    }

    private static FeeResult unresolved(FeeResult result) {
        result.feeRate = null;
        result.feeAmount = null;
        result.feeOutcome = 'UNRESOLVED';
        result.feeOutcomeLabel = Label.Return_Fee_Unresolved;
        result.feeResolved = false;
        return result;
    }

    private static String normalize(String value) {
        return String.isBlank(value) ? null : value.trim().toUpperCase();
    }
}
