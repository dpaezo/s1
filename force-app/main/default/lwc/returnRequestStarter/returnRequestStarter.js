import { LightningElement, api } from 'lwc';
import getOrderLines from '@salesforce/apex/ReturnRequestController.getOrderLines';
import getReturnFeePreview from '@salesforce/apex/ReturnRequestController.getReturnFeePreview';
import submitReturnRequestWithResult from '@salesforce/apex/ReturnRequestController.submitReturnRequestWithResult';
import getBuyerStatus from '@salesforce/apex/ReturnRequestRmaBuyerStatusController.getBuyerStatus';
import timelineTitleLabel from '@salesforce/label/c.Return_Request_Timeline_Title';
import timelineEmptyLabel from '@salesforce/label/c.Return_Request_Timeline_Empty';
import timelineRefreshLabel from '@salesforce/label/c.Return_Request_Timeline_Refresh';
import timelineErrorLabel from '@salesforce/label/c.Return_Request_Timeline_Error';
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
import quantityInputLabel from '@salesforce/label/c.Return_Request_Quantity_Label';
import shippedQuantityMaxTemplate from '@salesforce/label/c.Return_Request_Shipped_Quantity_Max';
import invalidQuantityTemplate from '@salesforce/label/c.Return_Request_Invalid_Quantity';
import submissionKeyUnavailableLabel from '@salesforce/label/c.Return_Request_Submission_Key_Unavailable';
import submissionKeyConflictLabel from '@salesforce/label/c.Return_Request_Submission_Key_Conflict';
import submissionKeyCompletedLabel from '@salesforce/label/c.Return_Request_Submission_Key_Completed';

const CURRENCY_CODE = 'USD';

export default class ReturnRequestStarter extends LightningElement {
    _recordId;
    _configuredOrderId;
    _activeOrderId;
    _submissionCorrelationId;
    _submissionSignature;
    _submissionStorageKey;
    _feePreviewSequences = {};
    _feePreviewSequence = 0;
    _loadSequence = 0;
    _submitSequence = 0;
    isLoading = false;
    isSubmitting = false;
    hasSubmitted = false;
    returnRequestId = null;
    statusTimeline = [];
    timelineError = '';
    lines = [];
    selectedLineIds = [];
    errorMessage = '';
    successMessage = '';

    title = titleLabel;
    timelineTitle = timelineTitleLabel;
    timelineEmptyMessage = timelineEmptyLabel;
    refreshTimelineLabel = timelineRefreshLabel;
    instructions = instructionsLabel;
    loadingText = loadingLabel;
    noLinesText = noLinesLabel;
    successText = successLabel;
    submitErrorText = submitErrorLabel;
    reasonLabel = reasonLabel;
    feeLabel = feeLabel;
    unresolvedFeeText = unresolvedFeeLabel;
    quantityInputLabel = quantityInputLabel;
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
        this._submissionCorrelationId = null;
        this._submissionSignature = null;
        this._submissionStorageKey = null;
        this._feePreviewSequences = {};
        this._loadSequence += 1;
        this._submitSequence += 1;
        this.isLoading = false;
        this.isSubmitting = false;
        this.hasSubmitted = false;
        this.returnRequestId = null;
        this.statusTimeline = [];
        this.timelineError = '';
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

    get hasTimeline() {
        return Boolean(this.statusTimeline?.length);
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
        return this.isSubmitting
            || this.selectedLineIds.length === 0
            || this.lines.some((line) => line.selected
                && (line.feePreviewLoading === true || line.feePreviewFailed === true));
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
                const initialSelected = line.previewSelected === true;
                const initialReasonCode = line.previewReasonCode || '';
                const initialQuantity = this.defaultReturnQuantity(line.shippedQuantity);
                return this.applyFeePreview({
                    ...line,
                    selected: initialSelected,
                    showReasonPicker: returnReasonOptions.length > 0,
                    selectionDisabled: line.eligibleForOrdinaryReturn !== true,
                    destinationText: line.destinationName
                        ? this.formatLabel(hazmatDestinationTemplate, [line.destinationName])
                        : '',
                    selectionLabel: this.formatLabel(selectLineLabel, [
                        line.productName || unknownProductLabel,
                        line.orderItemNumber,
                        line.shippedQuantity ?? ''
                    ]),
                    shippedQuantityMaxText: this.formatLabel(shippedQuantityMaxTemplate, [line.shippedQuantity ?? '']),
                    requestedQuantity: initialQuantity,
                    reasonCode: initialReasonCode,
                    reasonOptions: [
                        { label: noFeeWaiverLabel, value: '' },
                        ...returnReasonOptions.map((option) => ({ label: option.label, value: option.value }))
                    ],
                    returnReasonOptions,
                    feePreviewLoading: false,
                    feePreviewFailed: false,
                    baseFeeRate: line.feeRate,
                    baseFeeBasis: line.feeBasis,
                    baseFeeAmount: line.feeAmount,
                    baseFeeOutcome: line.feeOutcome,
                    baseFeeOutcomeLabel: line.feeOutcomeLabel
                });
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
        this.lines = this.lines.map((line) => line.lineId === lineId
            ? { ...line, selected: isSelected, reasonCode: isSelected ? line.reasonCode : '' }
            : line);
        if (isSelected) {
            if (!this.selectedLineIds.includes(lineId)) {
                this.selectedLineIds = [...this.selectedLineIds, lineId];
            }
        } else {
            this.selectedLineIds = this.selectedLineIds.filter((selectedId) => selectedId !== lineId);
        }
        this.errorMessage = '';
        void this.refreshFeePreview(lineId);
    }

    handleQuantityChange(event) {
        const lineId = event.target.dataset.lineId;
        if (this.isSubmitting) {
            return;
        }
        this.lines = this.lines.map((line) => line.lineId === lineId
            ? { ...line, requestedQuantity: event.target.value }
            : line);
        this.errorMessage = '';
        void this.refreshFeePreview(lineId);
    }

    handleReasonChange(event) {
        const lineId = event.target.dataset.lineId;
        const reasonCode = event.detail.value;
        if (this.isSubmitting) {
            return;
        }
        this.lines = this.lines.map((line) => line.lineId === lineId
            ? { ...line, reasonCode }
            : line);
        this.errorMessage = '';
        void this.refreshFeePreview(lineId);
    }

    async refreshFeePreview(lineId) {
        const line = this.lines.find((candidate) => candidate.lineId === lineId);
        if (!line || !this._activeOrderId) {
            return;
        }
        const orderId = this._activeOrderId;
        const sequence = ++this._feePreviewSequence;
        this._feePreviewSequences[lineId] = sequence;
        if (!line.selected) {
            this.lines = this.lines.map((candidate) => candidate.lineId === lineId
                ? {
                    ...candidate,
                    feePreviewLoading: false,
                    feePreviewFailed: false,
                    feeRate: null,
                    feeResolved: false,
                    unitReturnValue: null,
                    baseFeeRate: null,
                    baseFeeBasis: null,
                    baseFeeAmount: null,
                    baseFeeOutcome: 'UNRESOLVED',
                    baseFeeOutcomeLabel: unresolvedFeeLabel,
                    feeDisplayRate: null,
                    feeBasis: null,
                    feeAmount: null,
                    feeOutcome: 'UNRESOLVED',
                    feeOutcomeLabel: unresolvedFeeLabel,
                    showFeeAmount: false,
                    showUnresolvedFee: false
                }
                : candidate);
            return;
        }
        const requested = Number(line.requestedQuantity);
        const maximum = Number(line.shippedQuantity);
        const fractionalPart = String(line.requestedQuantity ?? '').split('.')[1] || '';
        const hasExcessPrecision = fractionalPart.replace(/0+$/, '').length > 3;
        if (!Number.isFinite(requested) || requested <= 0 || requested > maximum || hasExcessPrecision) {
            this.lines = this.lines.map((candidate) => candidate.lineId === lineId
                ? {
                    ...candidate,
                    feeRate: null,
                    feeResolved: false,
                    feeDisplayRate: null,
                    feeBasis: null,
                    feeAmount: null,
                    feePreviewLoading: false,
                    feePreviewFailed: true,
                    unitReturnValue: null,
                    baseFeeRate: null,
                    baseFeeBasis: null,
                    baseFeeAmount: null,
                    baseFeeOutcome: 'UNRESOLVED',
                    baseFeeOutcomeLabel: unresolvedFeeLabel,
                    feeOutcome: 'UNRESOLVED',
                    feeOutcomeLabel: unresolvedFeeLabel,
                    showFeeAmount: false,
                    showUnresolvedFee: Boolean(candidate.selected)
                }
                : candidate);
            this.errorMessage = this.formatLabel(invalidQuantityTemplate, [line.orderItemNumber, line.shippedQuantity]);
            return;
        }

        this.lines = this.lines.map((candidate) => candidate.lineId === lineId
            ? {
                ...candidate,
                feePreviewLoading: true,
                feePreviewFailed: false,
                feeRate: null,
                feeResolved: false,
                unitReturnValue: null,
                baseFeeRate: null,
                baseFeeBasis: null,
                baseFeeAmount: null,
                baseFeeOutcome: 'UNRESOLVED',
                baseFeeOutcomeLabel: unresolvedFeeLabel,
                feeDisplayRate: null,
                feeBasis: null,
                feeAmount: null,
                feeOutcome: 'UNRESOLVED',
                feeOutcomeLabel: unresolvedFeeLabel,
                showFeeAmount: false,
                showUnresolvedFee: false
            }
            : candidate);
        try {
            const preview = await getReturnFeePreview({
                orderId,
                sourceOrderItemId: lineId,
                requestedQuantity: requested,
                reasonCode: line.reasonCode
            });
            if (orderId !== this._activeOrderId
                || sequence !== this._feePreviewSequences[lineId]
                || !this.lines.some((candidate) => candidate.lineId === lineId)) {
                return;
            }
            this.lines = this.lines.map((candidate) => candidate.lineId === lineId
                ? this.applyFeePreview({
                    ...candidate,
                    unitReturnValue: preview.unitReturnValue,
                    feePreviewLoading: false,
                    feePreviewFailed: false,
                    baseFeeRate: preview.feeRate,
                    baseFeeBasis: preview.feeBasis,
                    baseFeeAmount: preview.feeAmount,
                    baseFeeOutcome: preview.feeOutcome,
                    baseFeeOutcomeLabel: preview.feeOutcomeLabel
                })
                : candidate);
        } catch (error) {
            if (orderId === this._activeOrderId && sequence === this._feePreviewSequences[lineId]) {
                this.lines = this.lines.map((candidate) => candidate.lineId === lineId
                    ? {
                        ...candidate,
                        feePreviewLoading: false,
                        feePreviewFailed: true,
                        unitReturnValue: null,
                        baseFeeRate: null,
                        baseFeeBasis: null,
                        baseFeeAmount: null,
                        baseFeeOutcome: 'UNRESOLVED',
                        baseFeeOutcomeLabel: unresolvedFeeLabel,
                        feeDisplayRate: null,
                        feeBasis: null,
                        feeAmount: null,
                        feeOutcome: 'UNRESOLVED',
                        feeOutcomeLabel: unresolvedFeeLabel,
                        showFeeAmount: false,
                        showUnresolvedFee: Boolean(candidate.selected)
                    }
                    : candidate);
                this.errorMessage = this.errorText(error, this.submitErrorText);
            }
        }
    }

    applyFeePreview(line) {
        const feeOutcome = line.baseFeeOutcome;
        return {
            ...line,
            feeDisplayRate: line.baseFeeRate,
            feeBasis: line.baseFeeBasis,
            feeAmount: line.baseFeeAmount,
            feeOutcome,
            feeOutcomeLabel: line.baseFeeOutcomeLabel,
            showFeeAmount: Boolean(line.selected && feeOutcome !== 'UNRESOLVED'),
            showUnresolvedFee: Boolean(line.selected && feeOutcome === 'UNRESOLVED')
        };
    }

    defaultReturnQuantity(shippedQuantity) {
        const available = Number(shippedQuantity);
        if (!Number.isFinite(available) || available <= 0) {
            return null;
        }
        return available;
    }

    getOrCreateSubmissionCorrelationId(orderId, selectedLines) {
        const signature = JSON.stringify(selectedLines.map((line) => ({
            lineId: line.lineId,
            quantity: String(Number(line.requestedQuantity)),
            reasonCode: line.reasonCode || ''
        })));
        if (this._submissionCorrelationId && signature === this._submissionSignature) {
            return this._submissionCorrelationId;
        }
        if (signature !== this._submissionSignature || !this._submissionStorageKey) {
            this._submissionCorrelationId = null;
            this._submissionSignature = signature;
            this._submissionStorageKey = `return-request-submission:${orderId}:${signature}`;
        }
        try {
            const savedKey = window.localStorage.getItem(this._submissionStorageKey);
            if (savedKey) {
                this._submissionCorrelationId = savedKey;
                return savedKey;
            }
        } catch (storageError) {
            // Browser storage can be unavailable; the component still keeps a stable key for in-page retries.
        }
        const generatedKey = this.createSubmissionCorrelationId();
        if (generatedKey) {
            this.storeSubmissionCorrelationId(this._submissionStorageKey, generatedKey);
        }
        return generatedKey;
    }

    storeSubmissionCorrelationId(storageKey, correlationId) {
        if (!storageKey || !correlationId) {
            return;
        }
        if (storageKey === this._submissionStorageKey) {
            this._submissionCorrelationId = correlationId;
        }
        try {
            window.localStorage.setItem(storageKey, correlationId);
        } catch (storageError) {
            // The component property still preserves the key for in-page retries.
        }
    }

    clearSubmissionCorrelationId(orderId, storageKey) {
        if (orderId === this._activeOrderId) {
            this._submissionCorrelationId = null;
            this._submissionSignature = null;
        }
        if (storageKey) {
            try {
                window.localStorage.removeItem(storageKey);
            } catch (storageError) {
                // No further action is needed when browser storage is unavailable.
            }
        }
    }

    createSubmissionCorrelationId() {
        if (!window.crypto || typeof window.crypto.getRandomValues !== 'function') {
            return null;
        }
        const bytes = new Uint8Array(16);
        window.crypto.getRandomValues(bytes);
        bytes[6] = (bytes[6] & 0x0f) | 0x40;
        bytes[8] = (bytes[8] & 0x3f) | 0x80;
        const hex = Array.from(bytes, (byte) => byte.toString(16).padStart(2, '0')).join('');
        return `${hex.slice(0, 8)}-${hex.slice(8, 12)}-${hex.slice(12, 16)}-${hex.slice(16, 20)}-${hex.slice(20)}`;
    }

    async handleSubmit() {
        if (this.isSubmitDisabled) {
            return;
        }
        const orderId = this._activeOrderId;
        const selectedLines = this.lines.filter((line) => line.selected);
        const invalidLine = selectedLines.find((line) => {
            const requested = Number(line.requestedQuantity);
            const maximum = Number(line.shippedQuantity);
            const fractionalPart = String(line.requestedQuantity ?? '').split('.')[1] || '';
            const hasExcessPrecision = fractionalPart.replace(/0+$/, '').length > 3;
            return !Number.isFinite(requested)
                || requested <= 0
                || requested > maximum
                || hasExcessPrecision;
        });
        if (invalidLine) {
            this.errorMessage = this.formatLabel(invalidQuantityTemplate, [
                invalidLine.orderItemNumber,
                invalidLine.shippedQuantity
            ]);
            return;
        }
        const submissionCorrelationId = this.getOrCreateSubmissionCorrelationId(orderId, selectedLines);
        const submissionStorageKey = this._submissionStorageKey;
        if (!submissionCorrelationId) {
            this.errorMessage = submissionKeyUnavailableLabel;
            return;
        }
        const attemptedLines = selectedLines.map((line) => ({ ...line }));
        const returnLinesJson = JSON.stringify(selectedLines.map((line) => ({
            lineId: line.lineId,
            quantity: Number(line.requestedQuantity),
            reasonCode: line.reasonCode,
            unitReturnValue: line.unitReturnValue,
            feeRate: line.feeDisplayRate,
            feeOutcome: line.feeOutcome
        })));
        const submitSequence = ++this._submitSequence;
        this.isSubmitting = true;
        this.lines = this.lines.map((line) => ({ ...line, selectionDisabled: true }));
        this.errorMessage = '';
        try {
            const submissionResult = await submitReturnRequestWithResult({
                orderId,
                returnLinesJson,
                submissionCorrelationId
            });
            // Keep the canonical key after acceptance; DP-5 may still be pending and retries must reuse it.
            if (submissionResult?.submissionCorrelationId) {
                this.storeSubmissionCorrelationId(
                    submissionStorageKey,
                    submissionResult.submissionCorrelationId
                );
            }
            if (submitSequence === this._submitSequence && orderId === this._activeOrderId) {
                this.successMessage = this.successText;
                this.hasSubmitted = true;
                this.returnRequestId = submissionResult?.requestId;
                this.statusTimeline = [];
                this.timelineError = '';
                this.lines = [];
                this.selectedLineIds = [];
                await this.refreshTimeline();
            }
        } catch (error) {
            const serverMessage = error?.body?.message;
            const pendingKeyConflict = serverMessage === submissionKeyConflictLabel;
            const completedRequestKey = serverMessage === submissionKeyCompletedLabel;
            if (serverMessage && (!pendingKeyConflict || completedRequestKey)) {
                this.clearSubmissionCorrelationId(orderId, submissionStorageKey);
            }
            if (submitSequence === this._submitSequence && orderId === this._activeOrderId) {
                const submitMessage = this.errorText(error, this.submitErrorText);
                await this.loadLines(orderId);
                if (submitSequence === this._submitSequence && orderId === this._activeOrderId) {
                    const restoredSelectedIds = new Set();
                    this.lines = this.lines.map((line) => {
                        const previousLine = attemptedLines.find((attempted) => attempted.lineId === line.lineId);
                        if (!previousLine) {
                            return line;
                        }
                        const canRestoreSelection = line.eligibleForOrdinaryReturn === true
                            && line.sourceDataAvailable === true;
                        if (canRestoreSelection) {
                            restoredSelectedIds.add(line.lineId);
                        }
                        return this.applyFeePreview({
                            ...line,
                            selected: canRestoreSelection,
                            requestedQuantity: previousLine.requestedQuantity,
                            reasonCode: canRestoreSelection ? previousLine.reasonCode : ''
                        });
                    });
                    this.selectedLineIds = [...restoredSelectedIds];
                    await Promise.all(
                        [...restoredSelectedIds].map((lineId) => this.refreshFeePreview(lineId))
                    );
                    if (submitSequence !== this._submitSequence || orderId !== this._activeOrderId) {
                        return;
                    }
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

    async refreshTimeline() {
        const requestId = this.returnRequestId;
        if (!requestId) {
            return;
        }
        try {
            const buyerStatus = await getBuyerStatus({ requestId });
            if (this.returnRequestId === requestId) {
                this.statusTimeline = buyerStatus?.statusTimeline || [];
                this.timelineError = '';
            }
        } catch (error) {
            if (this.returnRequestId === requestId) {
                this.timelineError = timelineErrorLabel;
            }
        }
    }

    handleRefreshTimeline() {
        return this.refreshTimeline();
    }

    formatLabel(template, values) {
        return template.replace(/\{(\d+)\}/g, (match, index) => values[index] ?? '');
    }

    errorText(error, fallback) {
        return error?.body?.message || fallback;
    }
}
