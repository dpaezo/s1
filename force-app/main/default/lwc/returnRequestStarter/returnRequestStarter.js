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
import reasonLabel from '@salesforce/label/c.Return_Fee_Reason_Label';
import noFeeWaiverLabel from '@salesforce/label/c.Return_Fee_Select_Reason';
import feeLabel from '@salesforce/label/c.Return_Fee_Preview_Label';
import unresolvedFeeLabel from '@salesforce/label/c.Return_Fee_Unresolved';
import waivedFeeLabel from '@salesforce/label/c.Return_Fee_Waived';

const CURRENCY_CODE = 'USD';

export default class ReturnRequestStarter extends LightningElement {
    _recordId;
    _configuredOrderId;
    _activeOrderId;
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
    reasonLabel = reasonLabel;
    feeLabel = feeLabel;
    unresolvedFeeText = unresolvedFeeLabel;
    currencyCode = CURRENCY_CODE;

    @api
    get recordId() {
        return this._recordId;
    }

    set recordId(value) {
        if (value === this._recordId) {
            return;
        }
        this._recordId = value;
        this.resetForOrder(this._configuredOrderId || value);
    }

    @api
    get orderId() {
        return this._configuredOrderId;
    }

    set orderId(value) {
        if (value === this._configuredOrderId) {
            return;
        }
        this._configuredOrderId = value;
        this.resetForOrder(value || this._recordId);
    }

    resetForOrder(orderId) {
        this._activeOrderId = orderId;
        this._loadSequence += 1;
        this._submitSequence += 1;
        this.isLoading = false;
        this.isSubmitting = false;
        this.hasSubmitted = false;
        this.lines = [];
        this.selectedLineIds = [];
        this.errorMessage = '';
        this.successMessage = '';
        if (orderId) {
            this.loadLines(orderId);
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
        return Boolean(this._activeOrderId)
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
            if (requestSequence !== this._loadSequence || orderId !== this._activeOrderId) {
                return;
            }
            this.lines = (result || []).map((line) => {
                const returnReasonOptions = line.returnReasonOptions || [];
                const showReasonPicker = returnReasonOptions.length > 0;
                const initialSelected = line.previewSelected === true;
                const initialReasonCode = line.previewReasonCode || '';
                const initialReason = returnReasonOptions.find((option) => option.value === initialReasonCode);
                const initialWaiver = initialReason?.waivesFee === true;
                const initialFeeOutcome = initialWaiver ? 'WAIVED' : line.feeOutcome;
                return {
                    ...line,
                    selected: initialSelected,
                    showReasonPicker,
                    selectionDisabled: line.eligibleForOrdinaryReturn !== true,
                    destinationText: line.destinationName
                        ? this.formatLabel(hazmatDestinationTemplate, [line.destinationName])
                        : '',
                    selectionLabel: this.formatLabel(selectLineLabel, [
                        line.productName || unknownProductLabel,
                        line.orderItemNumber,
                        line.quantity
                    ]),
                    reasonCode: initialReasonCode,
                    reasonOptions: [
                        { label: noFeeWaiverLabel, value: '' },
                        ...returnReasonOptions.map((option) => ({ label: option.label, value: option.value }))
                    ],
                    returnReasonOptions,
                    baseFeeRate: line.feeRate,
                    baseFeeAmount: line.feeAmount,
                    baseFeeOutcome: line.feeOutcome,
                    baseFeeOutcomeLabel: line.feeOutcomeLabel,
                    feeDisplayRate: initialWaiver ? 0 : line.feeRate,
                    feeAmount: initialWaiver ? 0 : line.feeAmount,
                    feeOutcome: initialFeeOutcome,
                    feeOutcomeLabel: initialWaiver ? waivedFeeLabel : line.feeOutcomeLabel,
                    showFeeAmount: Boolean(initialSelected && initialFeeOutcome !== 'UNRESOLVED'),
                    showUnresolvedFee: Boolean(initialSelected && initialFeeOutcome === 'UNRESOLVED')
                };
            });
            this.selectedLineIds = this.lines.filter((line) => line.selected).map((line) => line.lineId);
        } catch (error) {
            if (requestSequence === this._loadSequence && orderId === this._activeOrderId) {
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
        this.lines = this.lines.map((line) => {
            if (line.lineId !== lineId) {
                return line;
            }
            const reasonCode = isSelected ? line.reasonCode : '';
            const selectedReason = line.returnReasonOptions.find((option) => option.value === reasonCode);
            const isWaived = isSelected && selectedReason?.waivesFee === true;
            const feeOutcome = isWaived ? 'WAIVED' : line.baseFeeOutcome;
            return {
                ...line,
                selected: isSelected,
                reasonCode,
                feeDisplayRate: isWaived ? 0 : line.baseFeeRate,
                feeAmount: isWaived ? 0 : line.baseFeeAmount,
                feeOutcome,
                feeOutcomeLabel: isWaived ? waivedFeeLabel : line.baseFeeOutcomeLabel,
                showFeeAmount: Boolean(isSelected && feeOutcome !== 'UNRESOLVED'),
                showUnresolvedFee: Boolean(isSelected && feeOutcome === 'UNRESOLVED')
            };
        });
        if (isSelected) {
            if (!this.selectedLineIds.includes(lineId)) {
                this.selectedLineIds = [...this.selectedLineIds, lineId];
            }
        } else {
            this.selectedLineIds = this.selectedLineIds.filter((selectedId) => selectedId !== lineId);
        }
        this.errorMessage = '';
    }

    handleReasonChange(event) {
        const lineId = event.target.dataset.lineId;
        const reasonCode = event.detail.value;
        if (this.isSubmitting) {
            return;
        }
        this.lines = this.lines.map((line) => {
            if (line.lineId !== lineId) {
                return line;
            }
            const selectedReason = line.returnReasonOptions.find((option) => option.value === reasonCode);
            const isWaived = selectedReason?.waivesFee === true;
            const feeOutcome = isWaived ? 'WAIVED' : line.baseFeeOutcome;
            return {
                ...line,
                reasonCode,
                feeDisplayRate: isWaived ? 0 : line.baseFeeRate,
                feeAmount: isWaived ? 0 : line.baseFeeAmount,
                feeOutcome,
                feeOutcomeLabel: isWaived ? waivedFeeLabel : line.baseFeeOutcomeLabel,
                showFeeAmount: Boolean(line.selected && feeOutcome !== 'UNRESOLVED'),
                showUnresolvedFee: Boolean(line.selected && feeOutcome === 'UNRESOLVED')
            };
        });
        this.errorMessage = '';
    }

    async handleSubmit() {
        if (this.isSubmitDisabled) {
            return;
        }
        const orderId = this._activeOrderId;
        const sourceOrderItemIds = [...this.selectedLineIds];
        const feePreviewJson = JSON.stringify(this.lines
            .filter((line) => line.selected)
            .map((line) => ({
                lineId: line.lineId,
                reasonCode: line.reasonCode,
                feeRate: line.feeDisplayRate,
                feeBasis: line.feeBasis,
                feeAmount: line.feeAmount,
                feeOutcome: line.feeOutcome
            })));
        const submitSequence = ++this._submitSequence;
        this.isSubmitting = true;
        this.lines = this.lines.map((line) => ({ ...line, selectionDisabled: true }));
        this.errorMessage = '';
        try {
            await submitReturn({ orderId, sourceOrderItemIds, feePreviewJson });
            if (submitSequence === this._submitSequence && orderId === this._activeOrderId) {
                this.successMessage = this.successText;
                this.hasSubmitted = true;
                this.lines = [];
                this.selectedLineIds = [];
            }
        } catch (error) {
            if (submitSequence === this._submitSequence && orderId === this._activeOrderId) {
                const submitMessage = this.errorText(error, this.submitErrorText);
                await this.loadLines(orderId);
                if (submitSequence === this._submitSequence && orderId === this._activeOrderId) {
                    const refreshFailed = Boolean(this.errorMessage);
                    this.errorMessage = refreshFailed
                        ? this.formatLabel(submitRefreshErrorTemplate, [submitMessage])
                        : submitMessage;
                }
            }
        } finally {
            if (submitSequence === this._submitSequence && orderId === this._activeOrderId) {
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
