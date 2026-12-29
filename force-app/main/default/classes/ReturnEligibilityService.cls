public inherited sharing class ReturnEligibilityService {
    public class Result {
        @AuraEnabled public String status { get; set; }
        @AuraEnabled public String statusLabel { get; set; }
        @AuraEnabled public String reason { get; set; }
        @AuraEnabled public String returnMethod { get; set; }
        @AuraEnabled public String destinationName { get; set; }
        @AuraEnabled public String routeCode { get; set; }
        @AuraEnabled public Boolean eligibleForOrdinaryReturn { get; set; }
    }

    private static final Set<String> SUPPORTED_CATEGORY_CODES = new Set<String>{
        'FST', 'CHM', 'PWR', 'SAF', 'CTL', 'HOS', 'SPO'
    };
    private static final Set<String> NONRETURNABLE_CATEGORY_CODES = new Set<String>{
        'CTL', 'HOS', 'SPO'
    };

    public static Result evaluate(
        Date shipDate,
        Date releaseShipDate,
        String orderType,
        String categoryCode,
        String returnCondition,
        Boolean productIsHazmat,
        String homeBranchName,
        Boolean homeBranchAcceptsHazmat
    ) {
        String normalizedCategory = normalize(categoryCode);
        String normalizedCondition = normalize(returnCondition);
        String normalizedOrderType = normalize(orderType);

        if (normalizedCondition == 'DEFECTIVE'
            || normalizedCondition == 'OPENED_SAFETY_GEAR'
            || normalizedCondition == 'USED_POWER_TOOL') {
            return result(
                'WARRANTY_ROUTED',
                Label.Return_Eligibility_Warranty,
                null,
                null,
                false
            );
        }

        if (NONRETURNABLE_CATEGORY_CODES.contains(normalizedCategory)) {
            return result(
                'INELIGIBLE',
                Label.Return_Eligibility_Nonreturnable,
                null,
                null,
                false
            );
        }

        if (String.isBlank(normalizedCategory) || !SUPPORTED_CATEGORY_CODES.contains(normalizedCategory)) {
            return result(
                'UNRESOLVED',
                Label.Return_Eligibility_Unknown_Category,
                null,
                null,
                false
            );
        }

        if (String.isBlank(normalizedCondition) || !new Set<String>{ 'NEW' }.contains(normalizedCondition)) {
            return result(
                'UNRESOLVED',
                Label.Return_Eligibility_Unknown_Condition,
                null,
                null,
                false
            );
        }

        Boolean isBlanket = normalizedOrderType == 'BLANKET';
        if (!isBlanket && normalizedOrderType != 'STANDARD') {
            return result(
                'UNRESOLVED',
                Label.Return_Eligibility_Unknown_Order_Type,
                null,
                null,
                false
            );
        }

        Date anchorDate = isBlanket ? releaseShipDate : shipDate;
        if (anchorDate == null) {
            return result(
                'UNRESOLVED',
                isBlanket ? Label.Return_Eligibility_Missing_Release_Date : Label.Return_Eligibility_Missing_Ship_Date,
                null,
                null,
                false
            );
        }

        Integer ageInDays = anchorDate.daysBetween(Date.today());
        if (ageInDays < 0) {
            return result(
                'UNRESOLVED',
                Label.Return_Eligibility_Future_Date,
                null,
                null,
                false
            );
        }

        Integer allowedDays = isBlanket ? 90 : 30;
        if (ageInDays > allowedDays) {
            return result(
                'INELIGIBLE',
                Label.Return_Eligibility_Expired,
                null,
                null,
                false
            );
        }

        Boolean isHazmat = normalizedCategory == 'CHM' || productIsHazmat == true;
        if (isHazmat) {
            if (String.isBlank(homeBranchName)) {
                return result(
                    'UNRESOLVED',
                    Label.Return_Eligibility_Missing_Home_Branch,
                    Label.Return_Eligibility_Hazmat_Dropoff,
                    null,
                    false
                );
            }
            if (homeBranchAcceptsHazmat != true) {
                return result(
                    'UNRESOLVED',
                    Label.Return_Eligibility_Home_Branch_Rejects_Hazmat,
                    Label.Return_Eligibility_Hazmat_Dropoff,
                    null,
                    false
                );
            }
            return result(
                'ELIGIBLE',
                Label.Return_Eligibility_Hazmat_Eligible,
                Label.Return_Eligibility_Hazmat_Dropoff,
                homeBranchName,
                true
            );
        }

        return result(
            'ELIGIBLE',
            isBlanket ? Label.Return_Eligibility_Blanket_Eligible : Label.Return_Eligibility_Standard_Eligible,
            Label.Return_Eligibility_Ordinary_Method,
            null,
            true
        );
    }

    private static String normalize(String value) {
        return value == null ? null : value.trim().toUpperCase();
    }

    private static Result result(
        String status,
        String reason,
        String returnMethod,
        String destinationName,
        Boolean eligibleForOrdinaryReturn
    ) {
        Result value = new Result();
        value.status = status;
        value.statusLabel = status == 'ELIGIBLE'
            ? Label.Return_Eligibility_Status_Eligible
            : status == 'INELIGIBLE'
                ? Label.Return_Eligibility_Status_Ineligible
                : status == 'WARRANTY_ROUTED'
                    ? Label.Return_Eligibility_Status_Warranty
                    : Label.Return_Eligibility_Status_Unresolved;
        value.reason = reason;
        value.returnMethod = returnMethod;
        value.destinationName = destinationName;
        value.routeCode = eligibleForOrdinaryReturn == true
            ? (String.isBlank(destinationName) ? 'CARRIER_LABEL_PENDING' : 'HAZMAT_HOME_BRANCH_DROPOFF')
            : null;
        value.eligibleForOrdinaryReturn = eligibleForOrdinaryReturn;
        return value;
    }
}
