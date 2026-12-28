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

export default class ReturnRequestStatusTimeline extends LightningElement {
    _recordId;
    state;
    isLoading = false;
    errorMessage = '';

    title = timelineTitleLabel;
    emptyMessage = timelineEmptyLabel;
    refreshLabel = timelineRefreshLabel;
    statusLabel = statusLabel;
    rmaNumberLabel = rmaNumberLabel;
    instructionsLabel = instructionsLabel;
    loadingLabel = loadingLabel;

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
        if (this.isConnected && value) {
            this.refreshTimeline();
        }
    }

    connectedCallback() {
        if (this.recordId) {
            this.refreshTimeline();
        }
    }

    get hasTimeline() {
        return Boolean(this.state?.statusTimeline?.length);
    }

    async refreshTimeline() {
        if (!this.recordId) {
            return;
        }
        this.isLoading = true;
        this.errorMessage = '';
        try {
            this.state = await getBuyerStatus({ requestId: this.recordId });
        } catch (error) {
            this.state = undefined;
            this.errorMessage = timelineErrorLabel;
        } finally {
            this.isLoading = false;
        }
    }
}
