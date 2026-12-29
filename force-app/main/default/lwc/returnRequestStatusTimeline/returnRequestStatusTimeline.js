import { LightningElement, api } from 'lwc';
import getBuyerStatus from '@salesforce/apex/ReturnRequestRmaBuyerStatusController.getBuyerStatus';
import timelineTitleLabel from '@salesforce/label/c.Return_Request_Timeline_Title';
import timelineEmptyLabel from '@salesforce/label/c.Return_Request_Timeline_Empty';
import timelineRefreshLabel from '@salesforce/label/c.Return_Request_Timeline_Refresh';
import timelineErrorLabel from '@salesforce/label/c.Return_Request_Timeline_Error';
import statusLabel from '@salesforce/label/c.Return_Rma_Simulation_Status';
import rmaNumberLabel from '@salesforce/label/c.Return_Rma_Simulation_Number';
import instructionsLabel from '@salesforce/label/c.Return_Rma_Simulation_Instructions';
import loadingLabel from '@salesforce/label/c.Return_Request_Loading';
import receiptCreditTitleLabel from '@salesforce/label/c.Return_Dp8_Simulation_Title';
import noConfirmedStatusLabel from '@salesforce/label/c.Return_Dp8_No_Confirmed_Status';
import receiptStatusLabel from '@salesforce/label/c.Return_Dp8_Receipt_Status';
import creditStatusLabel from '@salesforce/label/c.Return_Dp8_Credit_Status';
import creditNumberLabel from '@salesforce/label/c.Return_Dp8_Credit_Number';
import creditAmountLabel from '@salesforce/label/c.Return_Dp8_Credit_Amount';
import lastConfirmedLabel from '@salesforce/label/c.Return_Dp8_Last_Confirmed';
import creditPostedLabel from '@salesforce/label/c.Return_Dp8_Credit_Posted';
import creditNotPostedLabel from '@salesforce/label/c.Return_Dp8_Credit_Not_Posted';

export default class ReturnRequestStatusTimeline extends LightningElement {
    _recordId;
    state;
    recordVisitGeneration = 0;
    timelineRefreshGeneration = 0;
    freshnessTimerId;
    isLoading = false;
    errorMessage = '';

    title = timelineTitleLabel;
    emptyMessage = timelineEmptyLabel;
    refreshLabel = timelineRefreshLabel;
    statusLabel = statusLabel;
    rmaNumberLabel = rmaNumberLabel;
    instructionsLabel = instructionsLabel;
    loadingLabel = loadingLabel;
    receiptCreditTitle = receiptCreditTitleLabel;
    noConfirmedStatus = noConfirmedStatusLabel;
    receiptStatusLabel = receiptStatusLabel;
    creditStatusLabel = creditStatusLabel;
    creditNumberLabel = creditNumberLabel;
    creditAmountLabel = creditAmountLabel;
    lastConfirmedLabel = lastConfirmedLabel;
    creditPostedLabel = creditPostedLabel;
    creditNotPostedLabel = creditNotPostedLabel;

    @api
    get recordId() {
        return this._recordId;
    }

    set recordId(value) {
        if (value === this._recordId) {
            return;
        }
        this.clearFreshnessTimer();
        this._recordId = value;
        this.recordVisitGeneration += 1;
        this.timelineRefreshGeneration += 1;
        this.state = undefined;
        this.isLoading = false;
        this.errorMessage = '';
        if (this.isConnected && value) {
            this.refreshTimeline();
        }
    }

    connectedCallback() {
        if (this.recordId) {
            this.refreshTimeline();
        }
    }

    disconnectedCallback() {
        this.clearFreshnessTimer();
        this.recordVisitGeneration += 1;
        this.timelineRefreshGeneration += 1;
    }

    get hasTimeline() {
        return Boolean(this.state?.statusTimeline?.length);
    }

    get hasReceiptCreditLines() {
        return Boolean(this.state?.receiptCreditLines?.length);
    }

    get receiptCreditLines() {
        return (this.state?.receiptCreditLines || []).map((line) => ({
            ...line,
            showCreditMemoStatus: line.creditMemoReported,
            creditMemoStateLabel: line.creditMemoReported
                ? line.creditMemoPosted ? this.creditPostedLabel : this.creditNotPostedLabel
                : ''
        }));
    }

    async refreshTimeline() {
        const requestedRecordId = this.recordId;
        const requestedVisitGeneration = this.recordVisitGeneration;
        const requestedRefreshGeneration = ++this.timelineRefreshGeneration;
        if (!requestedRecordId) {
            return;
        }
        this.isLoading = true;
        this.errorMessage = '';
        try {
            const nextState = await getBuyerStatus({ requestId: requestedRecordId });
            if (requestedRecordId !== this.recordId ||
                requestedVisitGeneration !== this.recordVisitGeneration ||
                requestedRefreshGeneration !== this.timelineRefreshGeneration) {
                return;
            }
            this.state = nextState;
            this.scheduleFreshnessRefresh(nextState);
        } catch (error) {
            if (requestedRecordId !== this.recordId ||
                requestedVisitGeneration !== this.recordVisitGeneration ||
                requestedRefreshGeneration !== this.timelineRefreshGeneration) {
                return;
            }
            this.state = undefined;
            this.errorMessage = timelineErrorLabel;
        } finally {
            if (requestedRecordId === this.recordId &&
                requestedVisitGeneration === this.recordVisitGeneration &&
                requestedRefreshGeneration === this.timelineRefreshGeneration) {
                this.isLoading = false;
            }
        }
    }

    clearFreshnessTimer() {
        if (this.freshnessTimerId !== undefined) {
            clearTimeout(this.freshnessTimerId);
            this.freshnessTimerId = undefined;
        }
    }

    scheduleFreshnessRefresh(nextState) {
        this.clearFreshnessTimer();
        if (!nextState?.receiptCreditLines?.length || !nextState.receiptCreditFreshUntil) {
            return;
        }
        const freshnessExpiresAt = new Date(nextState.receiptCreditFreshUntil).getTime();
        if (!Number.isFinite(freshnessExpiresAt)) {
            return;
        }
        const requestedRecordId = this.recordId;
        const requestedVisitGeneration = this.recordVisitGeneration;
        this.freshnessTimerId = setTimeout(() => {
            this.freshnessTimerId = undefined;
            if (!this.isConnected || requestedRecordId !== this.recordId ||
                requestedVisitGeneration !== this.recordVisitGeneration ||
                !this.state?.receiptCreditLines?.length) {
                return;
            }
            this.state = {
                ...this.state,
                receiptCreditLines: [],
                receiptCreditFreshUntil: null
            };
            this.refreshTimeline();
        }, Math.max(0, freshnessExpiresAt - Date.now()));
    }
}
