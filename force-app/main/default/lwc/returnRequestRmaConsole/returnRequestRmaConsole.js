import { LightningElement, api } from 'lwc';
import getSimulationState from '@salesforce/apex/ReturnRequestRmaSimulationController.getSimulationState';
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
        this._recordId = value;
        this.state = undefined;
        this.recoveryConfirmed = false;
        if (this.isConnected && value) {
            this.refreshState();
        }
    }

    state;

    isBusy = false;
    errorMessage = '';
    recoveryConfirmed = false;
    scenario = 'SUCCESS';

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

    async refreshState() {
        const requestedRecordId = this.recordId;
        if (!requestedRecordId) {
            return;
        }
        try {
            const nextState = await getSimulationState({ requestId: requestedRecordId });
            if (requestedRecordId !== this.recordId) {
                return;
            }
            if (JSON.stringify(this.state) !== JSON.stringify(nextState)) {
                this.recoveryConfirmed = false;
            }
            this.state = nextState;
            this.errorMessage = '';
        } catch (error) {
            if (requestedRecordId !== this.recordId) {
                return;
            }
            this.recoveryConfirmed = false;
            this.state = undefined;
            this.errorMessage = errorLabel;
        }
    }

    handleScenarioChange(event) {
        this.scenario = event.detail.value;
    }

    async handleSubmit() {
        this.isBusy = true;
        this.errorMessage = '';
        try {
            await submitSimulation({ requestId: this.recordId, outcomeCode: this.scenario });
            await this.refreshState();
        } catch (error) {
            this.errorMessage = errorLabel;
        } finally {
            this.isBusy = false;
        }
    }

    async handleRefresh() {
        this.isBusy = true;
        await this.refreshState();
        this.isBusy = false;
    }

    handleRecoveryConfirmation(event) {
        this.recoveryConfirmed = event.target.checked;
    }

    async handleRecover() {
        if (this.recoveryDisabled) {
            return;
        }
        this.isBusy = true;
        this.errorMessage = '';
        try {
            await markSimulationWorkerFailed({
                requestId: this.recordId,
                expectedAttemptToken: this.state?.recoveryAttempt
            });
            this.recoveryConfirmed = false;
            await this.refreshState();
        } catch (error) {
            this.recoveryConfirmed = false;
            await this.refreshState();
            this.errorMessage = errorLabel;
        } finally {
            this.isBusy = false;
        }
    }

    async handleConfirmNoRma() {
        await this.resolveTimeout('NO_RMA_FOUND');
    }

    async handleConfirmRma() {
        await this.resolveTimeout('RMA_FOUND');
    }

    async resolveTimeout(resolutionCode) {
        this.isBusy = true;
        this.errorMessage = '';
        try {
            await reconcileTimeout({
                requestId: this.recordId,
                resolutionCode,
                expectedAttemptToken: this.state?.reconciliationAttempt
            });
            await this.refreshState();
        } catch (error) {
            await this.refreshState();
            this.errorMessage = errorLabel;
        } finally {
            this.isBusy = false;
        }
    }
}
