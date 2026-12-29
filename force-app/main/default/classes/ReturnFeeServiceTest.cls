@IsTest
private class ReturnFeeServiceTest {
    private static Datetime freshSyncTime() {
        return Datetime.now().addDays(-1);
    }

    private static Map<String, Boolean> noConfiguredReasons() {
        return new Map<String, Boolean>();
    }

    private static ReturnFeeService.FeeResult calculate(
        Decimal contractualRate,
        String sourceStatus,
        Datetime sourceLastSyncedAt,
        Decimal lineExtendedAmount,
        String reasonCode,
        Boolean warrantyRouted,
        Datetime calculationTime
    ) {
        return ReturnFeeService.calculateWithMappings(
            contractualRate,
            sourceStatus,
            sourceLastSyncedAt,
            lineExtendedAmount,
            reasonCode,
            warrantyRouted,
            calculationTime,
            noConfiguredReasons()
        );
    }

    @IsTest
    static void blankRateDefaultsToFifteenAndExplicitZeroStaysZero() {
        Datetime nowValue = Datetime.now();
        Test.startTest();
        ReturnFeeService.FeeResult blankRate = calculate(
            null, 'VALID', freshSyncTime(), 100, null, false, nowValue
        );
        ReturnFeeService.FeeResult zeroRate = calculate(
            0, 'VALID', freshSyncTime(), 100, null, false, nowValue
        );
        Test.stopTest();

        System.assertEquals(15, blankRate.feeRate);
        System.assertEquals(15.00, blankRate.feeAmount);
        System.assertEquals('CHARGED', blankRate.feeOutcome);
        System.assertEquals(true, blankRate.feeResolved);
        System.assertEquals(0, zeroRate.feeRate);
        System.assertEquals(0.00, zeroRate.feeAmount);
        System.assertEquals('CONTRACT_ZERO', zeroRate.feeOutcome);
    }

    @IsTest
    static void contractualRateAndLineCalculationRoundHalfUpToTwoDecimals() {
        Test.startTest();
        ReturnFeeService.FeeResult rateResult = calculate(
            5, 'VALID', freshSyncTime(), 10.10, null, false, Datetime.now()
        );
        Test.stopTest();

        System.assertEquals(5, rateResult.feeRate);
        System.assertEquals(10.10, rateResult.feeBasis);
        System.assertEquals(0.51, rateResult.feeAmount);
        System.assertEquals('CHARGED', rateResult.feeOutcome);
    }

    @IsTest
    static void staleConflictingMalformedUnavailableAndMissingTimestampsFailClosed() {
        Datetime nowValue = Datetime.now();
        List<String> invalidStatuses = new List<String>{
            'STALE', 'CONFLICTING', 'MALFORMED', 'UNAVAILABLE', null
        };
        List<ReturnFeeService.FeeResult> results = new List<ReturnFeeService.FeeResult>();
        Test.startTest();
        for (String statusValue : invalidStatuses) {
            results.add(calculate(5, statusValue, freshSyncTime(), 100, null, false, nowValue));
        }
        ReturnFeeService.FeeResult oldSync = calculate(
            5, 'VALID', nowValue.addDays(-8), 100, null, false, nowValue
        );
        ReturnFeeService.FeeResult futureSync = calculate(
            5, 'VALID', nowValue.addMinutes(6), 100, null, false, nowValue
        );
        ReturnFeeService.FeeResult badRate = calculate(
            101, 'VALID', freshSyncTime(), 100, null, false, nowValue
        );
        ReturnFeeService.FeeResult missingSync = calculate(
            5, 'VALID', null, 100, null, false, nowValue
        );
        Test.stopTest();

        for (Integer indexValue = 0; indexValue < results.size(); indexValue++) {
            String statusLabel = invalidStatuses[indexValue] == null
                ? 'missing-status'
                : invalidStatuses[indexValue];
            System.assertEquals('UNRESOLVED', results[indexValue].feeOutcome, statusLabel);
            System.assertEquals(null, results[indexValue].feeAmount, statusLabel);
            System.assertEquals(false, results[indexValue].feeResolved, statusLabel);
        }
        System.assertEquals('UNRESOLVED', oldSync.feeOutcome);
        System.assertEquals('UNRESOLVED', futureSync.feeOutcome);
        System.assertEquals('UNRESOLVED', badRate.feeOutcome);
        System.assertEquals('UNRESOLVED', missingSync.feeOutcome);
        System.assertEquals(100, oldSync.feeBasis);
        System.assertEquals(100, futureSync.feeBasis);
        System.assertEquals(100, badRate.feeBasis);
        System.assertEquals(100, missingSync.feeBasis);
    }

    @IsTest
    static void conflictingMappingFailsClosedWithoutChoosingAValue() {
        Datetime nowValue = Datetime.now();
        Map<String, Boolean> conflictingMapping = new Map<String, Boolean>{ 'TEST_ONLY_ERROR' => null };
        Test.startTest();
        ReturnFeeService.FeeResult conflict = ReturnFeeService.calculateWithMappings(
            15, 'VALID', freshSyncTime(), 100, 'TEST_ONLY_ERROR', false, nowValue, conflictingMapping
        );
        Test.stopTest();

        System.assertEquals('UNRESOLVED', conflict.feeOutcome);
        System.assertEquals(null, conflict.feeAmount);
        System.assertEquals(false, conflict.feeResolved);
    }

    @IsTest
    static void onlyAnExplicitlyConfiguredMappingWaivesAndWarrantyIsExcluded() {
        Datetime nowValue = Datetime.now();
        Map<String, Boolean> testOnlyMapping = noConfiguredReasons();
        testOnlyMapping.put('TEST_ONLY_ERROR', true);
        Test.startTest();
        ReturnFeeService.FeeResult mappedError = ReturnFeeService.calculateWithMappings(
            null, 'CONFLICTING', null, 1100, 'TEST_ONLY_ERROR', false, nowValue,
            testOnlyMapping
        );
        ReturnFeeService.FeeResult unconfiguredError = calculate(
            null, 'VALID', freshSyncTime(), 50, 'TEST_ONLY_ERROR', false, nowValue
        );
        ReturnFeeService.FeeResult warranty = calculate(
            15, 'UNAVAILABLE', null, 50, null, true, nowValue
        );
        Test.stopTest();

        System.assertEquals('WAIVED', mappedError.feeOutcome);
        System.assertEquals(0.00, mappedError.feeAmount);
        System.assertEquals('UNRESOLVED', unconfiguredError.feeOutcome);
        System.assertEquals('EXCLUDED_WARRANTY', warranty.feeOutcome);
        System.assertEquals(0.00, warranty.feeAmount);
    }

    @IsTest
    static void workshopApprovedErrorCategoriesAreTheOnlyConfiguredWaivers() {
        Test.startTest();
        List<ReturnFeeService.ReasonOption> options = ReturnFeeService.getReasonOptions();
        Boolean wrongItemIsKnown = ReturnFeeService.isKnownReason('wrong item shipped');
        Boolean transitDamageIsKnown = ReturnFeeService.isKnownReason('damaged in transit');
        Boolean unapprovedReasonIsKnown = ReturnFeeService.isKnownReason('TEST_ONLY_ERROR');
        ReturnFeeService.FeeResult waived = ReturnFeeService.calculate(
            null, 'CONFLICTING', null, 1100, 'wrong item shipped', false, Datetime.now()
        );
        Test.stopTest();

        System.assertEquals(2, options.size());
        System.assertEquals('WRONG ITEM SHIPPED', options[0].value);
        System.assertEquals(Label.Return_Fee_Reason_Wrong_Item_Shipped, options[0].label);
        System.assertEquals(true, options[0].waivesFee);
        System.assertEquals('DAMAGED IN TRANSIT', options[1].value);
        System.assertEquals(Label.Return_Fee_Reason_Damaged_In_Transit, options[1].label);
        System.assertEquals(true, options[1].waivesFee);
        System.assertEquals(true, wrongItemIsKnown);
        System.assertEquals(true, transitDamageIsKnown);
        System.assertEquals(false, unapprovedReasonIsKnown);
        System.assertEquals('WAIVED', waived.feeOutcome);
        System.assertEquals(0.00, waived.feeAmount);
    }
}
