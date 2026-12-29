import { LightningElement, api } from 'lwc';
import getManufacturerOptions from '@salesforce/apex/WarrantyClaimController.getManufacturerOptions';
import submitClaim from '@salesforce/apex/WarrantyClaimController.submitClaim';
import titleLabel from '@salesforce/label/c.Warranty_Claim_Title';
import instructionsLabel from '@salesforce/label/c.Warranty_Claim_Instructions';
import simulationLabel from '@salesforce/label/c.Warranty_Claim_Dev_Simulation';
import modelLabel from '@salesforce/label/c.Warranty_Claim_Model_Label';
import manufacturerLabel from '@salesforce/label/c.Warranty_Claim_Manufacturer_Label';
import manufacturerBlankLabel from '@salesforce/label/c.Warranty_Claim_Manufacturer_Blank';
import serialLabel from '@salesforce/label/c.Warranty_Claim_Serial_Label';
import purchaseDateLabel from '@salesforce/label/c.Warranty_Claim_Purchase_Date_Label';
import purchaseDateHelp from '@salesforce/label/c.Warranty_Claim_Purchase_Date_Help';
import inServiceDateLabel from '@salesforce/label/c.Warranty_Claim_In_Service_Date_Label';
import problemLabel from '@salesforce/label/c.Warranty_Claim_Problem_Label';
import photoLabel from '@salesforce/label/c.Warranty_Claim_Photo_Label';
import photoHelp from '@salesforce/label/c.Warranty_Claim_Photo_Help';
import submitLabel from '@salesforce/label/c.Warranty_Claim_Submit';
import submittingLabel from '@salesforce/label/c.Warranty_Claim_Submitting';
import successLabel from '@salesforce/label/c.Warranty_Claim_Success';
import submitFailedLabel from '@salesforce/label/c.Warranty_Claim_Submit_Failed';
import photoRequiredLabel from '@salesforce/label/c.Warranty_Claim_Photo_Required';
import photoInvalidLabel from '@salesforce/label/c.Warranty_Claim_Photo_Invalid';
import submissionKeyUnavailableLabel from '@salesforce/label/c.Warranty_Claim_Submission_Key_Unavailable';

export default class WarrantyClaimSubmission extends LightningElement {
    @api orderId;
    @api orderItemId;
    _modelName;
    model = '';
    manufacturerKey = '';
    serialNumber = '';
    purchaseDate = '';
    inServiceDate = '';
    problemDetails = '';
    photoFileName = '';
    photoBase64 = '';
    manufacturerOptions = [];
    isLoading = false;
    isSubmitted = false;
    errorMessage = '';
    successMessage = '';
    _activeStorageKey;

    title = titleLabel;
    instructions = instructionsLabel;
    simulationNotice = simulationLabel;
    modelInputLabel = modelLabel;
    manufacturerInputLabel = manufacturerLabel;
    serialInputLabel = serialLabel;
    purchaseDateInputLabel = purchaseDateLabel;
    purchaseDateHelpText = purchaseDateHelp;
    inServiceDateInputLabel = inServiceDateLabel;
    problemInputLabel = problemLabel;
    photoInputLabel = photoLabel;
    photoHelpText = photoHelp;
    submitText = submitLabel;
    successText = successLabel;

    @api
    get modelName() {
        return this._modelName;
    }

    set modelName(value) {
        this._modelName = value;
        if (!this.model) {
            this.model = value || '';
        }
    }

    connectedCallback() {
        if (this.modelName && !this.model) {
            this.model = this.modelName;
        }
        this.loadManufacturers();
    }

    get submitButtonLabel() {
        return this.isLoading ? submittingLabel : submitLabel;
    }

    get isSubmitDisabled() {
        return this.isLoading || this.isSubmitted;
    }

    get isModelRequired() {
        return !this.orderItemId;
    }

    get hasError() {
        return Boolean(this.errorMessage);
    }

    get hasSuccess() {
        return Boolean(this.successMessage);
    }

    get hasPhoto() {
        return Boolean(this.photoFileName && this.photoBase64);
    }

    async loadManufacturers() {
        try {
            const options = await getManufacturerOptions();
            this.manufacturerOptions = [
                { label: manufacturerBlankLabel, value: '' },
                ...(options || []).map((option) => ({ label: option.label, value: option.value }))
            ];
        } catch (error) {
            this.manufacturerOptions = [{ label: manufacturerBlankLabel, value: '' }];
        }
    }

    handleInputChange(event) {
        const fieldName = event.target.name;
        this[fieldName] = event.target.value;
        this.errorMessage = '';
    }

    async handlePhotoChange(event) {
        this.errorMessage = '';
        const selectedFile = event.target.files && event.target.files[0];
        if (!selectedFile) {
            this.photoFileName = '';
            this.photoBase64 = '';
            return;
        }
        const extension = selectedFile.name.split('.').pop().toLowerCase();
        const allowedExtension = ['jpg', 'jpeg', 'png'].includes(extension);
        const allowedType = !selectedFile.type || selectedFile.type === 'image/jpeg' || selectedFile.type === 'image/png';
        if (!allowedExtension || !allowedType) {
            this.photoFileName = '';
            this.photoBase64 = '';
            this.errorMessage = photoInvalidLabel;
            return;
        }
        try {
            const dataUrl = await this.readAsDataUrl(selectedFile);
            this.photoFileName = selectedFile.name;
            this.photoBase64 = dataUrl.split(',').pop();
        } catch (error) {
            this.photoFileName = '';
            this.photoBase64 = '';
            this.errorMessage = photoInvalidLabel;
        }
    }

    readAsDataUrl(file) {
        return new Promise((resolve, reject) => {
            const reader = new FileReader();
            reader.onload = () => resolve(reader.result);
            reader.onerror = () => reject(reader.error);
            reader.readAsDataURL(file);
        });
    }

    async handleSubmit() {
        if (this.isLoading || this.isSubmitted) {
            return;
        }
        this.errorMessage = '';
        this.successMessage = '';
        const inputs = [...this.template.querySelectorAll('lightning-input, lightning-combobox, lightning-textarea')];
        const valid = inputs.reduce((allValid, input) => {
            input.reportValidity();
            return allValid && input.checkValidity();
        }, true);
        if (!valid) {
            return;
        }
        if (!this.hasPhoto) {
            this.errorMessage = photoRequiredLabel;
            return;
        }

        this.isLoading = true;
        try {
            const submissionKey = await this.getOrCreateSubmissionKey();
            if (!submissionKey) {
                this.errorMessage = submissionKeyUnavailableLabel;
                return;
            }
            await submitClaim({
                model: this.model,
                manufacturerKey: this.manufacturerKey || null,
                serialNumber: this.serialNumber,
                purchaseDate: this.purchaseDate || null,
                inServiceDate: this.inServiceDate,
                problemDetails: this.problemDetails,
                photoFileName: this.photoFileName,
                photoBase64: this.photoBase64,
                submissionKey,
                orderId: this.orderId || null,
                orderItemId: this.orderItemId || null
            });
            this.clearStoredKey();
            this.isSubmitted = true;
            this.successMessage = successLabel;
        } catch (error) {
            this.errorMessage = error?.body?.message || submitFailedLabel;
        } finally {
            this.isLoading = false;
        }
    }

    async getOrCreateSubmissionKey() {
        const signatureValues = [
            this.model,
            this.manufacturerKey,
            this.serialNumber,
            this.purchaseDate,
            this.inServiceDate,
            this.problemDetails,
            this.photoFileName,
            this.photoBase64,
            this.orderId || '',
            this.orderItemId || ''
        ];
        const signature = await this.digest(JSON.stringify(signatureValues));
        if (!signature) {
            return null;
        }
        this._memorySubmissionKeys = this._memorySubmissionKeys || {};
        if (this._memorySubmissionKeys[signature]) {
            return this._memorySubmissionKeys[signature];
        }
        this._activeSignature = signature;
        this._activeStorageKey = `warranty-claim-submission:${signature}`;
        try {
            const savedKey = window.localStorage.getItem(this._activeStorageKey);
            if (savedKey) {
                this._memorySubmissionKeys[signature] = savedKey;
                return savedKey;
            }
        } catch (storageError) {
            // The in-memory key still makes retries idempotent during this page session.
        }
        const newKey = this.createUuid();
        if (newKey) {
            this._memorySubmissionKeys[signature] = newKey;
            try {
                window.localStorage.setItem(this._activeStorageKey, newKey);
            } catch (storageError) {
                // The in-memory key remains available for retries during this page session.
            }
        }
        return newKey;
    }

    async digest(value) {
        if (!window.crypto?.subtle || typeof TextEncoder === 'undefined') {
            return null;
        }
        try {
            const bytes = new TextEncoder().encode(value);
            const result = await window.crypto.subtle.digest('SHA-256', bytes);
            return Array.from(new Uint8Array(result), (byte) => byte.toString(16).padStart(2, '0')).join('');
        } catch (digestError) {
            return null;
        }
    }

    createUuid() {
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

    clearStoredKey() {
        if (!this._activeStorageKey) {
            return;
        }
        try {
            window.localStorage.removeItem(this._activeStorageKey);
        } catch (storageError) {
            // A stale opaque key is harmless and contains no form values.
        }
        if (this._memorySubmissionKeys && this._activeSignature) {
            delete this._memorySubmissionKeys[this._activeSignature];
        }
        this._activeStorageKey = null;
        this._activeSignature = null;
    }
}
