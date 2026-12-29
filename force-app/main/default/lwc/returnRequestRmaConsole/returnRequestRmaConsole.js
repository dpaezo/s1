import { LightningElement, api } from 'lwc';
import getSimulationState from '@salesforce/apex/ReturnRequestRmaSimulationController.getSimulationState';
import simulateStatusRefresh from '@salesforce/apex/ReturnRequestRmaSimulationController.simulateStatusRefresh';
import dp8TitleLabel from '@salesforce/label/c.Return_Dp8_Simulation_Title';
import dp8NoticeLabel from '@salesforce/label/c.Return_Dp8_Simulation_Notice';
import dp8ScenarioLabel from '@salesforce/label/c.Return_Dp8_Simulation_Scenario';
import dp8ReceiptConfirmedOption from '@salesforce/label/c.Return_Dp8_Option_Receipt_Confirmed';
import dp8PartialReceiptOption from '@salesforce/label/c.Return_Dp8_Option_Partial_Receipt';
import dp8NoCreditOption from '@salesforce/label/c.Return_Dp8_Option_No_Credit';
import dp8CreditPostedOption from '@salesforce/label/c.Return_Dp8_Option_Credit_Posted';
import dp8CreditZeroOption from '@salesforce/label/c.Return_Dp8_Option_Credit_Zero';
import dp8MissingMemoOption from '@salesforce/label/c.Return_Dp8_Option_Missing_Memo_Details';
import dp8QueryFailureOption from '@salesforce/label/c.Return_Dp8_Option_Query_Failure';
import dp8UnmatchedLineOption from '@salesforce/label/c.Return_Dp8_Option_Unmatched_Line';
import dp8StaleResponseOption from '@salesforce/label/c.Return_Dp8_Option_Stale_Response';
import dp8MissingLineOption from '@salesforce/label/c.Return_Dp8_Option_Missing_Line';
import dp8DuplicateResponseOption from '@salesforce/label/c.Return_Dp8_Option_Duplicate_Response';
import dp8RunLabel from '@salesforce/label/c.Return_Dp8_Run_Refresh';
import dp8RefreshStateLabel from '@salesforce/label/c.Return_Dp8_Refresh_State';
import dp8LastAttemptedLabel from '@salesforce/label/c.Return_Dp8_Last_Attempted';
import dp8LastSuccessfulLabel from '@salesforce/label/c.Return_Dp8_Last_Successful';
import dp8RefreshErrorLabel from '@salesforce/label/c.Return_Dp8_Refresh_Error';
import dp8LineLabel from '@salesforce/label/c.Return_Dp8_Line';
import dp8ReceiptStatusLabel from '@salesforce/label/c.Return_Dp8_Receipt_Status';
import dp8CreditStatusLabel from '@salesforce/label/c.Return_Dp8_Credit_Status';
import dp8CreditNumberLabel from '@salesforce/label/c.Return_Dp8_Credit_Number';
import dp8CreditAmountLabel from '@salesforce/label/c.Return_Dp8_Credit_Amount';
import dp8LastConfirmedLabel from '@salesforce/label/c.Return_Dp8_Last_Confirmed';
import dp8CreditPostedLabel from '@salesforce/label/c.Return_Dp8_Credit_Posted';
import dp8CreditNotPostedLabel from '@salesforce/label/c.Return_Dp8_Credit_Not_Posted';
import dp8NoStatusLabel from '@salesforce/label/c.Return_Dp8_No_Confirmed_Status';
import dp8RefreshConfirmedLabel from '@salesforce/label/c.Return_Dp8_Refresh_Confirmed';
import dp8RefreshPartialLabel from '@salesforce/label/c.Return_Dp8_Refresh_Partial';
import dp8RefreshIncompleteLabel from '@salesforce/label/c.Return_Dp8_Refresh_Incomplete';
import dp8RefreshStaleLabel from '@salesforce/label/c.Return_Dp8_Refresh_Stale';
import dp8RefreshStaleDetailLabel from '@salesforce/label/c.Return_Dp8_Refresh_Stale_Detail';
import dp8RefreshFailureDetailLabel from '@salesforce/label/c.Return_Dp8_Refresh_Failure_Detail';
import dp8RefreshFailedLabel from '@salesforce/label/c.Return_Dp8_Refresh_Failed';
import dp8SourceUpdatedLabel from '@salesforce/label/c.Return_Dp8_Source_Updated_At';
import submitSimulation from '@salesforce/apex/ReturnRequestRmaSimulationController.submitSimulation';
import reconcileTimeout from '@salesforce/apex/ReturnRequestRmaSimulationController.reconcileTimeout';
import markSimulationWorkerFailed from '@salesforce/apex/ReturnRequestRmaSimulationController.markSimulationWorkerFailed';
import recoveryWarningLabel from '@salesforce/label/c.Return_Rma_Simulation_Recovery_Warning';
import recoveryConfirmLabel from '@salesforce/label/c.Return_Rma_Simulation_Recovery_Confirm';
import recoveryButtonLabel from '@salesforce/label/c.Return_Rma_Simulation_Recovery_Button';
import titleLabel from '@salesforce/label/c.Return_Rma_Simulation_Title';
import noticeLabel from '@salesforce/label/c.Return_Rma_Simulation_Notice';
import scenarioLabel from '@salesforce/label/c.Return_Rma_Simulation_Scenario';
import successOptionLabel from '@salesforce/label/c.Return_Rma_Simulation_Success_Option';
import validationOptionLabel from '@salesforce/label/c.Return_Rma_Simulation_Validation_Option';
import transportOptionLabel from '@salesforce/label/c.Return_Rma_Simulation_Transport_Option';
import timeoutOptionLabel from '@salesforce/label/c.Return_Rma_Simulation_Timeout_Option';
import submitLabel from '@salesforce/label/c.Return_Rma_Simulation_Run';
import submittingLabel from '@salesforce/label/c.Return_Rma_Simulation_Submitting';
import refreshLabel from '@salesforce/label/c.Return_Rma_Simulation_Refresh';
import statusLabel from '@salesforce/label/c.Return_Rma_Simulation_Status';
import rmaNumberLabel from '@salesforce/label/c.Return_Rma_Simulation_Number';
import instructionsLabel from '@salesforce/label/c.Return_Rma_Simulation_Instructions';
import failureDetailLabel from '@salesforce/label/c.Return_Rma_Simulation_Failure_Detail';
import reconcileTitle from '@salesforce/label/c.Return_Rma_Simulation_Reconcile_Title';
import confirmNoRmaLabel from '@salesforce/label/c.Return_Rma_Simulation_Confirm_No_Rma';
import confirmRmaLabel from '@salesforce/label/c.Return_Rma_Simulation_Confirm_Rma';
import errorLabel from '@salesforce/label/c.Return_Rma_Simulation_Error';
import timelineTitleLabel from '@salesforce/label/c.Return_Staff_Timeline_Title';
import timelineEmptyLabel from '@salesforce/label/c.Return_Staff_Timeline_Empty';
import timelineSourceLabel from '@salesforce/label/c.Return_Staff_Timeline_Source';
import currentStatusTimeLabel from '@salesforce/label/c.Return_Staff_Current_Status_Time';
import currentStatusSourceLabel from '@salesforce/label/c.Return_Staff_Current_Status_Source';
import currentStatusSourceReferenceLabel from '@salesforce/label/c.Return_Staff_Current_Status_Source_Reference';
import incomingTitleLabel from '@salesforce/label/c.Return_Staff_Hazmat_Incoming_Title';
import incomingEmptyLabel from '@salesforce/label/c.Return_Staff_Branch_Incoming_Empty';
import branchNotificationStatusLabel from '@salesforce/label/c.Return_Staff_Branch_Notification_Status';
import buyerEmailOutcomeLabel from '@salesforce/label/c.Return_Staff_Email_Outcome';
import buyerEmailIssueLabel from '@salesforce/label/c.Return_Staff_Email_Issue';
import incomingItemTemplate from '@salesforce/label/c.Return_Staff_Incoming_Item';
import notificationQueuedLabel from '@salesforce/label/c.Return_Notification_Status_Queued';
import notificationSentLabel from '@salesforce/label/c.Return_Notification_Status_Sent';
import notificationFailedLabel from '@salesforce/label/c.Return_Notification_Status_Failed';
import notificationNoRecipientLabel from '@salesforce/label/c.Return_Notification_Status_No_Recipient';
import notificationNotRequiredLabel from '@salesforce/label/c.Return_Notification_Status_Not_Required';
import notificationUnknownLabel from '@salesforce/label/c.Return_Notification_Status_Unknown';

export default class ReturnRequestRmaConsole extends LightningElement {
    _recordId;

    @api
    get recordId() {
        return this._recordId;
    }

    set recordId(value) {
        if (value === this._recordId) {
            return;
        }
        this.clearStatusFreshnessTimer();
        this._recordId = value;
        this.recordVisitGeneration += 1;
        this.actionGeneration += 1;
        this.state = undefined;
        this.isBusy = false;
        this.errorMessage = '';
        this.recoveryConfirmed = false;
        this.statusSimulationMessage = '';
        if (this.isConnected && value) {
            this.refreshState();
        }
    }

    state;
    recordVisitGeneration = 0;
    stateRefreshGeneration = 0;
    actionGeneration = 0;
    statusFreshnessTimer;

    isBusy = false;
    errorMessage = '';
    recoveryConfirmed = false;
    scenario = 'SUCCESS';
    statusScenario = 'RECEIPT_CONFIRMED';
    statusSimulationMessage = '';
    dp8Title = dp8TitleLabel;
    dp8Notice = dp8NoticeLabel;
    dp8ScenarioLabel = dp8ScenarioLabel;
    dp8RunLabel = dp8RunLabel;
    dp8RefreshStateLabel = dp8RefreshStateLabel;
    dp8LastAttemptedLabel = dp8LastAttemptedLabel;
    dp8LastSuccessfulLabel = dp8LastSuccessfulLabel;
    dp8RefreshErrorLabel = dp8RefreshErrorLabel;
    dp8LineLabel = dp8LineLabel;
    dp8ReceiptStatusLabel = dp8ReceiptStatusLabel;
    dp8CreditStatusLabel = dp8CreditStatusLabel;
    dp8CreditNumberLabel = dp8CreditNumberLabel;
    dp8CreditAmountLabel = dp8CreditAmountLabel;
    dp8LastConfirmedLabel = dp8LastConfirmedLabel;
    dp8SourceUpdatedLabel = dp8SourceUpdatedLabel;
    dp8CreditPostedLabel = dp8CreditPostedLabel;
    dp8CreditNotPostedLabel = dp8CreditNotPostedLabel;
    dp8NoStatusLabel = dp8NoStatusLabel;
    dp8RefreshConfirmedLabel = dp8RefreshConfirmedLabel;
    dp8RefreshPartialLabel = dp8RefreshPartialLabel;
    dp8RefreshIncompleteLabel = dp8RefreshIncompleteLabel;
    dp8RefreshStaleLabel = dp8RefreshStaleLabel;
    dp8RefreshFailedLabel = dp8RefreshFailedLabel;

    title = titleLabel;
    notice = noticeLabel;
    scenarioLabel = scenarioLabel;
    statusLabel = statusLabel;
    rmaNumberLabel = rmaNumberLabel;
    instructionsLabel = instructionsLabel;
    failureDetailLabel = failureDetailLabel;
    reconcileTitle = reconcileTitle;
    confirmNoRmaLabel = confirmNoRmaLabel;
    confirmRmaLabel = confirmRmaLabel;
    recoveryWarningLabel = recoveryWarningLabel;
    recoveryConfirmLabel = recoveryConfirmLabel;
    recoveryButtonLabel = recoveryButtonLabel;
    submittingLabel = submittingLabel;
    refreshLabel = refreshLabel;
    submitLabel = submitLabel;
    timelineTitle = timelineTitleLabel;
    timelineEmptyMessage = timelineEmptyLabel;
    timelineSourceTemplate = timelineSourceLabel;
    currentStatusTimeLabel = currentStatusTimeLabel;
    currentStatusSourceLabel = currentStatusSourceLabel;
    currentStatusSourceReferenceLabel = currentStatusSourceReferenceLabel;
    incomingTitle = incomingTitleLabel;
    incomingEmptyMessage = incomingEmptyLabel;
    branchNotificationStatusLabel = branchNotificationStatusLabel;
    buyerEmailOutcomeLabel = buyerEmailOutcomeLabel;
    buyerEmailIssueLabel = buyerEmailIssueLabel;
    incomingItemTemplate = incomingItemTemplate;

    connectedCallback() {
        if (this.recordId) {
            this.refreshState();
        }
    }

    disconnectedCallback() {
        this.clearStatusFreshnessTimer();
        this.recordVisitGeneration += 1;
        this.stateRefreshGeneration += 1;
        this.actionGeneration += 1;
    }

    get scenarioOptions() {
        return [
            { label: successOptionLabel, value: 'SUCCESS' },
            { label: validationOptionLabel, value: 'VALIDATION_ERROR' },
            { label: transportOptionLabel, value: 'TRANSPORT_FAILURE' },
            { label: timeoutOptionLabel, value: 'TIMEOUT' }
        ];
    }

    get hasState() {
        return Boolean(this.state);
    }

    get statusScenarioOptions() {
        return [
            { label: dp8ReceiptConfirmedOption, value: 'RECEIPT_CONFIRMED' },
            { label: dp8PartialReceiptOption, value: 'PARTIAL_RECEIPT' },
            { label: dp8NoCreditOption, value: 'NO_CREDIT' },
            { label: dp8CreditPostedOption, value: 'CREDIT_POSTED' },
            { label: dp8CreditZeroOption, value: 'CREDIT_ZERO' },
            { label: dp8MissingMemoOption, value: 'MISSING_MEMO_DETAILS' },
            { label: dp8QueryFailureOption, value: 'QUERY_FAILURE' },
            { label: dp8UnmatchedLineOption, value: 'UNMATCHED_LINE' },
            { label: dp8StaleResponseOption, value: 'STALE_RESPONSE' },
            { label: dp8MissingLineOption, value: 'MISSING_LINE' },
            { label: dp8DuplicateResponseOption, value: 'DUPLICATE_RESPONSE' }
        ];
    }

    get hasReceiptCreditLines() {
        return Boolean(this.state?.receiptCreditLines?.length);
    }

    get receiptCreditLines() {
        return (this.state?.receiptCreditLines || []).map((line) => ({
            ...line,
            creditMemoStatusLabel: line.creditMemoStatus === 'POSTED'
                ? line.creditMemoNumber && line.creditMemoAmount !== null && line.creditMemoAmount !== undefined
                    ? this.dp8CreditPostedLabel
                    : this.dp8RefreshIncompleteLabel
                : line.creditMemoStatus === 'NOT_POSTED'
                    ? this.dp8CreditNotPostedLabel
                    : '',
            showCreditMemoStatus: Boolean(line.creditMemoStatus),
            showCreditMemoDetails: line.creditMemoStatus === 'POSTED' && Boolean(line.creditMemoNumber) &&
                line.creditMemoAmount !== null && line.creditMemoAmount !== undefined,
            refreshStateLabel: this.refreshStateText(line.refreshState)
        }));
    }

    refreshStateText(value) {
        switch (value) {
            case 'CONFIRMED': return this.dp8RefreshConfirmedLabel;
            case 'PARTIAL': return this.dp8RefreshPartialLabel;
            case 'INCOMPLETE': return this.dp8RefreshIncompleteLabel;
            case 'STALE': return this.dp8RefreshStaleLabel;
            case 'FAILED': return this.dp8RefreshFailedLabel;
            default: return this.dp8NoStatusLabel;
        }
    }

    get hasTimeline() {
        return Boolean(this.state?.statusTimeline?.length);
    }

    get hasIncomingItems() {
        return Boolean(this.state?.incomingItems?.length);
    }

    get branchNotificationDisplay() {
        return this.notificationOutcomeLabel(this.state?.branchNotificationStatus);
    }

    notificationOutcomeLabel(value) {
        switch (value) {
            case 'Queued':
                return notificationQueuedLabel;
            case 'Sent':
                return notificationSentLabel;
            case 'Failed':
                return notificationFailedLabel;
            case 'No Recipient':
                return notificationNoRecipientLabel;
            case 'Not Required':
                return notificationNotRequiredLabel;
            default:
                return value ? notificationUnknownLabel : '';
        }
    }

    get timelineEntries() {
        return (this.state?.statusTimeline || []).map((entry) => ({
            ...entry,
            sourceLabel: `${this.timelineSourceTemplate.replace('{0}', entry.sourceName || '')} ${entry.sourceReference || ''}`,
            emailNotificationStatus: this.notificationOutcomeLabel(entry.emailNotificationStatus)
        }));
    }

    get incomingItems() {
        return (this.state?.incomingItems || []).map((item) => ({
            ...item,
            displayText: this.incomingItemTemplate
                .replace('{0}', item.productName || '')
                .replace('{1}', String(item.quantity ?? ''))
                .replace('{2}', item.destination || '')
        }));
    }

    get submitDisabled() {
        return this.isBusy || !this.state?.canSubmit;
    }

    get submitButtonLabel() {
        return this.isBusy ? submittingLabel : submitLabel;
    }

    get recoveryDisabled() {
        return this.isBusy || !this.recoveryConfirmed;
    }

    async refreshState(actionToken) {
        const requestedRecordId = this.recordId;
        const requestedVisitGeneration = this.recordVisitGeneration;
        const requestedStateRefreshGeneration = ++this.stateRefreshGeneration;
        if (!requestedRecordId) {
            return;
        }
        try {
            const nextState = await getSimulationState({ requestId: requestedRecordId });
            if (requestedRecordId !== this.recordId ||
                requestedVisitGeneration !== this.recordVisitGeneration ||
                requestedStateRefreshGeneration !== this.stateRefreshGeneration ||
                (actionToken && !this.isCurrentAction(actionToken))) {
                return;
            }
            if (JSON.stringify(this.state) !== JSON.stringify(nextState)) {
                this.recoveryConfirmed = false;
            }
            this.state = nextState;
            this.errorMessage = '';
            this.scheduleStatusFreshnessRefresh(nextState);
        } catch (error) {
            if (requestedRecordId !== this.recordId ||
                requestedVisitGeneration !== this.recordVisitGeneration ||
                requestedStateRefreshGeneration !== this.stateRefreshGeneration ||
                (actionToken && !this.isCurrentAction(actionToken))) {
                return;
            }
            this.recoveryConfirmed = false;
            this.state = undefined;
            this.errorMessage = errorLabel;
        }
    }

    clearStatusFreshnessTimer() {
        if (this.statusFreshnessTimer !== undefined) {
            clearTimeout(this.statusFreshnessTimer);
            this.statusFreshnessTimer = undefined;
        }
    }

    scheduleStatusFreshnessRefresh(nextState) {
        this.clearStatusFreshnessTimer();
        if (nextState?.erpStatusRefreshStateLabel !== this.dp8RefreshConfirmedLabel ||
            !nextState.receiptCreditLines?.length || !nextState.erpStatusFreshUntil) {
            return;
        }
        const freshnessExpiresAt = new Date(nextState.erpStatusFreshUntil).getTime();
        if (!Number.isFinite(freshnessExpiresAt)) {
            return;
        }
        const requestedRecordId = this.recordId;
        const requestedVisitGeneration = this.recordVisitGeneration;
        this.statusFreshnessTimer = setTimeout(() => {
            this.statusFreshnessTimer = undefined;
            const currentState = this.state;
            if (!this.isConnected || requestedRecordId !== this.recordId ||
                requestedVisitGeneration !== this.recordVisitGeneration ||
                currentState?.erpStatusRefreshStateLabel !== this.dp8RefreshConfirmedLabel) {
                return;
            }
            this.state = {
                ...currentState,
                erpStatusRefreshStateLabel: this.dp8RefreshStaleLabel,
                erpStatusRefreshError: dp8RefreshStaleDetailLabel,
                receiptCreditLines: (currentState.receiptCreditLines || []).map((line) => ({
                    ...line,
                    refreshState: 'STALE',
                    refreshError: dp8RefreshStaleDetailLabel
                }))
            };
            if (!this.isBusy) {
                this.refreshState();
            }
        }, Math.max(0, freshnessExpiresAt - Date.now()));
    }

    beginAction() {
        this.stateRefreshGeneration += 1;
        return {
            requestId: this.recordId,
            visitGeneration: this.recordVisitGeneration,
            actionGeneration: ++this.actionGeneration
        };
    }

    isCurrentAction(actionToken) {
        return Boolean(actionToken) && actionToken.requestId === this.recordId &&
            actionToken.visitGeneration === this.recordVisitGeneration &&
            actionToken.actionGeneration === this.actionGeneration;
    }

    handleScenarioChange(event) {
        this.scenario = event.detail.value;
    }

    async handleSubmit() {
        const actionToken = this.beginAction();
        const outcomeCode = this.scenario;
        this.isBusy = true;
        this.errorMessage = '';
        try {
            await submitSimulation({ requestId: actionToken.requestId, outcomeCode });
            if (!this.isCurrentAction(actionToken)) {
                return;
            }
            await this.refreshState(actionToken);
        } catch (error) {
            if (this.isCurrentAction(actionToken)) {
                this.errorMessage = errorLabel;
            }
        } finally {
            if (this.isCurrentAction(actionToken)) {
                this.isBusy = false;
            }
        }
    }

    handleStatusScenarioChange(event) {
        this.statusScenario = event.detail.value;
    }

    async handleStatusSimulation() {
        if (!this.state?.canSimulateStatusRefresh) {
            return;
        }
        const actionToken = this.beginAction();
        const requestedScenario = this.statusScenario;
        this.isBusy = true;
        this.errorMessage = '';
        this.statusSimulationMessage = '';
        try {
            const message = await simulateStatusRefresh({
                requestId: actionToken.requestId,
                scenarioCode: requestedScenario
            });
            if (!this.isCurrentAction(actionToken)) {
                return;
            }
            this.statusSimulationMessage = message;
            await this.refreshState(actionToken);
        } catch (error) {
            if (this.isCurrentAction(actionToken)) {
                this.clearStatusFreshnessTimer();
                if (this.state) {
                    this.state = {
                        ...this.state,
                        erpStatusRefreshStateLabel: this.dp8RefreshFailedLabel,
                        erpStatusRefreshError: dp8RefreshFailureDetailLabel,
                        receiptCreditLines: (this.state.receiptCreditLines || []).map((line) => ({
                            ...line,
                            refreshState: 'FAILED',
                            refreshError: dp8RefreshFailureDetailLabel
                        }))
                    };
                }
                this.errorMessage = errorLabel;
            }
        } finally {
            if (this.isCurrentAction(actionToken)) {
                this.isBusy = false;
            }
        }
    }

    async handleRefresh() {
        const actionToken = this.beginAction();
        this.isBusy = true;
        try {
            await this.refreshState(actionToken);
        } finally {
            if (this.isCurrentAction(actionToken)) {
                this.isBusy = false;
            }
        }
    }

    handleRecoveryConfirmation(event) {
        this.recoveryConfirmed = event.target.checked;
    }

    async handleRecover() {
        if (this.recoveryDisabled) {
            return;
        }
        const actionToken = this.beginAction();
        const expectedAttemptToken = this.state?.recoveryAttempt;
        this.isBusy = true;
        this.errorMessage = '';
        try {
            await markSimulationWorkerFailed({
                requestId: actionToken.requestId,
                expectedAttemptToken
            });
            if (!this.isCurrentAction(actionToken)) {
                return;
            }
            this.recoveryConfirmed = false;
            await this.refreshState(actionToken);
        } catch (error) {
            if (!this.isCurrentAction(actionToken)) {
                return;
            }
            this.recoveryConfirmed = false;
            await this.refreshState(actionToken);
            if (this.isCurrentAction(actionToken)) {
                this.errorMessage = errorLabel;
            }
        } finally {
            if (this.isCurrentAction(actionToken)) {
                this.isBusy = false;
            }
        }
    }

    async handleConfirmNoRma() {
        await this.resolveTimeout('NO_RMA_FOUND');
    }

    async handleConfirmRma() {
        await this.resolveTimeout('RMA_FOUND');
    }

    async resolveTimeout(resolutionCode) {
        const actionToken = this.beginAction();
        const expectedAttemptToken = this.state?.reconciliationAttempt;
        this.isBusy = true;
        this.errorMessage = '';
        try {
            await reconcileTimeout({
                requestId: actionToken.requestId,
                resolutionCode,
                expectedAttemptToken
            });
            if (!this.isCurrentAction(actionToken)) {
                return;
            }
            await this.refreshState(actionToken);
        } catch (error) {
            if (!this.isCurrentAction(actionToken)) {
                return;
            }
            await this.refreshState(actionToken);
            if (this.isCurrentAction(actionToken)) {
                this.errorMessage = errorLabel;
            }
        } finally {
            if (this.isCurrentAction(actionToken)) {
                this.isBusy = false;
            }
        }
    }
}
