import { LightningElement, api } from 'lwc';
import getOrderLines from '@salesforce/apex/ReturnRequestController.getOrderLines';
import submitReturn from '@salesforce/apex/ReturnRequestController.submitReturn';
import titleLabel from '@salesforce/label/c.Return_Request_Title';
import instructionsLabel from '@salesforce/label/c.Return_Request_Instructions';
import loadingLabel from '@salesforce/label/c.Return_Request_Loading';
import noLinesLabel from '@salesforce/label/c.Return_Request_No_Lines';
import submitLabel from '@salesforce/label/c.Return_Request_Submit';
import submittingLabel from '@salesforce/label/c.Return_Request_Submitting';
import successLabel from '@salesforce/label/c.Return_Request_Success';
import loadErrorLabel from '@salesforce/label/c.Return_Request_Load_Error';
import submitErrorLabel from '@salesforce/label/c.Return_Request_Submit_Error';
import submitRefreshErrorTemplate from '@salesforce/label/c.Return_Request_Submit_Refresh_Error';
import selectLineLabel from '@salesforce/label/c.Return_Request_Select_Line_Label';
import unknownProductLabel from '@salesforce/label/c.Return_Request_Unknown_Product';
import selectedCountTemplate from '@salesforce/label/c.Return_Request_Selected_Count';
import hazmatDestinationTemplate from '@salesforce/label/c.Return_Request_Hazmat_Destination';

export default class ReturnRequestStarter extends LightningElement {
    _recordId;
    _loadSequence = 0;
    _submitSequence = 0;
    isLoading = false;
    isSubmitting = false;
    hasSubmitted = false;
    lines = [];
    selectedLineIds = [];
    errorMessage = '';
    successMessage = '';

    title = titleLabel;
    instructions = instructionsLabel;
    loadingText = loadingLabel;
    noLinesText = noLinesLabel;
    successText = successLabel;
    submitErrorText = submitErrorLabel;

    @api
    get recordId() {
        return this._recordId;
    }

    set recordId(value) {
        if (value === this._recordId) {
            return;
        }
        this._recordId = value;
        this._loadSequence += 1;
        this._submitSequence += 1;
        this.isLoading = false;
        this.isSubmitting = false;
        this.hasSubmitted = false;
        this.lines = [];
        this.selectedLineIds = [];
        this.errorMessage = '';
        this.successMessage = '';
        if (value) {
            this.loadLines(value);
        }
    }

    get submitLabel() {
        return this.isSubmitting ? submittingLabel : submitLabel;
    }

    get selectedCountMessage() {
        return this.formatLabel(selectedCountTemplate, [this.selectedLineIds.length]);
    }

    get showError() {
        return Boolean(this.errorMessage);
    }

    get showSuccess() {
        return Boolean(this.successMessage);
    }

    get showLines() {
        return !this.isLoading && this.lines.length > 0;
    }

    get showNoLines() {
        return Boolean(this._recordId)
            && !this.isLoading
            && !this.showError
            && !this.hasSubmitted
            && this.lines.length === 0;
    }

    get isSubmitDisabled() {
        return this.isSubmitting || this.selectedLineIds.length === 0;
    }

    async loadLines(orderId) {
        const requestSequence = ++this._loadSequence;
        this.isLoading = true;
        this.errorMessage = '';
        this.successMessage = '';
        this.hasSubmitted = false;
        try {
            const result = await getOrderLines({ orderId });
            if (requestSequence !== this._loadSequence || orderId !== this._recordId) {
                return;
            }
            this.lines = (result || []).map((line) => ({
                ...line,
                selected: false,
                selectionDisabled: line.eligibleForOrdinaryReturn !== true,
                destinationText: line.destinationName
                    ? this.formatLabel(hazmatDestinationTemplate, [line.destinationName])
                    : '',
                selectionLabel: this.formatLabel(selectLineLabel, [
                    line.productName || unknownProductLabel,
                    line.orderItemNumber,
                    line.quantity
                ])
            }));
            this.selectedLineIds = [];
        } catch (error) {
            if (requestSequence === this._loadSequence && orderId === this._recordId) {
                this.lines = [];
                this.selectedLineIds = [];
                this.errorMessage = this.errorText(error, loadErrorLabel);
            }
        } finally {
            if (requestSequence === this._loadSequence) {
                this.isLoading = false;
            }
        }
    }

    handleSelection(event) {
        const lineId = event.target.dataset.lineId;
        const isSelected = event.target.checked;
        const selectedLine = this.lines.find((line) => line.lineId === lineId);
        if (!selectedLine || selectedLine.eligibleForOrdinaryReturn !== true || this.isSubmitting) {
            return;
        }
        this.lines = this.lines.map((line) => (
            line.lineId === lineId ? { ...line, selected: isSelected } : line
        ));
        if (isSelected) {
            if (!this.selectedLineIds.includes(lineId)) {
                this.selectedLineIds = [...this.selectedLineIds, lineId];
            }
        } else {
            this.selectedLineIds = this.selectedLineIds.filter((selectedId) => selectedId !== lineId);
        }
        this.errorMessage = '';
    }

    async handleSubmit() {
        if (this.selectedLineIds.length === 0 || this.isSubmitting) {
            return;
        }
        const orderId = this._recordId;
        const sourceOrderItemIds = [...this.selectedLineIds];
        const submitSequence = ++this._submitSequence;
        this.isSubmitting = true;
        this.lines = this.lines.map((line) => ({ ...line, selectionDisabled: true }));
        this.errorMessage = '';
        try {
            await submitReturn({ orderId, sourceOrderItemIds });
            if (submitSequence === this._submitSequence && orderId === this._recordId) {
                this.successMessage = this.successText;
                this.hasSubmitted = true;
                this.lines = [];
                this.selectedLineIds = [];
            }
        } catch (error) {
            if (submitSequence === this._submitSequence && orderId === this._recordId) {
                const submitMessage = this.errorText(error, this.submitErrorText);
                await this.loadLines(orderId);
                if (submitSequence === this._submitSequence && orderId === this._recordId) {
                    const refreshFailed = Boolean(this.errorMessage);
                    this.errorMessage = refreshFailed
                        ? this.formatLabel(submitRefreshErrorTemplate, [submitMessage])
                        : submitMessage;
                }
            }
        } finally {
            if (submitSequence === this._submitSequence && orderId === this._recordId) {
                this.isSubmitting = false;
            }
        }
    }

    formatLabel(template, values) {
        return template.replace(/\{(\d+)\}/g, (match, index) => values[index] ?? '');
    }

    errorText(error, fallback) {
        return error?.body?.message || error?.message || fallback;
    }
}
