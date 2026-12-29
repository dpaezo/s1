import { LightningElement, api } from 'lwc';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';
import getOptions from '@salesforce/apex/WarrantyClaimFollowUpController.getOptions';
import getClaimWorklist from '@salesforce/apex/WarrantyClaimFollowUpController.getClaimWorklist';
import getFollowUp from '@salesforce/apex/WarrantyClaimFollowUpController.getFollowUp';
import saveFollowUp from '@salesforce/apex/WarrantyClaimFollowUpController.saveFollowUp';
import titleText from '@salesforce/label/c.Warranty_Claim_Followup_Title';
import descriptionText from '@salesforce/label/c.Warranty_Claim_Followup_Description';
import simulationBannerText from '@salesforce/label/c.Warranty_Claim_Followup_Simulation_Banner';
import loadErrorText from '@salesforce/label/c.Warranty_Claim_Followup_Load_Error';
import emptyText from '@salesforce/label/c.Warranty_Claim_Followup_Empty';
import caseNumberText from '@salesforce/label/c.Warranty_Claim_Followup_CaseNumber';
import manufacturerText from '@salesforce/label/c.Warranty_Claim_Followup_Manufacturer';
import submissionStatusText from '@salesforce/label/c.Warranty_Claim_Followup_Submission_Status';
import progressStatusText from '@salesforce/label/c.Warranty_Claim_Followup_Progress_Status';
import decisionText from '@salesforce/label/c.Warranty_Claim_Followup_Decision';
import submittedOnText from '@salesforce/label/c.Warranty_Claim_Followup_Submitted_On';
import submissionReferenceText from '@salesforce/label/c.Warranty_Claim_Followup_Submission_Reference';
import submissionNotesText from '@salesforce/label/c.Warranty_Claim_Followup_Submission_Notes';
import responseDateText from '@salesforce/label/c.Warranty_Claim_Followup_Response_Date';
import responseSummaryText from '@salesforce/label/c.Warranty_Claim_Followup_Response_Summary';
import nextDateText from '@salesforce/label/c.Warranty_Claim_Followup_Next_Date';
import followUpActionText from '@salesforce/label/c.Warranty_Claim_Followup_Action';
import saveText from '@salesforce/label/c.Warranty_Claim_Followup_Save';
import savingText from '@salesforce/label/c.Warranty_Claim_Followup_Saving';
import savedText from '@salesforce/label/c.Warranty_Claim_Followup_Saved';
import refreshText from '@salesforce/label/c.Warranty_Claim_Followup_Refresh';
import openText from '@salesforce/label/c.Warranty_Claim_Followup_Open';
import selectClaimText from '@salesforce/label/c.Warranty_Claim_Followup_Select';
import noDecisionText from '@salesforce/label/c.Warranty_Claim_Followup_No_Decision';

export default class WarrantyClaimFollowUp extends LightningElement {
    @api recordId;
    claims = [];
    selectedClaimId;
    selectedClaim;
    submissionStatuses = [];
    progressStatuses = [];
    decisionOptions = [];
    errorMessage = '';
    isLoading = false;
    draft = this.emptyDraft();

    labels = {
        title: titleText,
        description: descriptionText,
        simulationBanner: simulationBannerText,
        empty: emptyText,
        caseNumber: caseNumberText,
        manufacturer: manufacturerText,
        submissionStatus: submissionStatusText,
        progressStatus: progressStatusText,
        decision: decisionText,
        submittedOn: submittedOnText,
        submissionReference: submissionReferenceText,
        submissionNotes: submissionNotesText,
        responseDate: responseDateText,
        responseSummary: responseSummaryText,
        nextDate: nextDateText,
        followUpAction: followUpActionText,
        refresh: refreshText,
        open: openText,
        selectClaim: selectClaimText
    };

    connectedCallback() {
        this.initialize();
    }

    get showQueue() {
        return !this.recordId && !this.selectedClaimId;
    }

    get showForm() {
        return Boolean(this.recordId || this.selectedClaimId);
    }

    get showBackToQueue() {
        return !this.recordId && Boolean(this.selectedClaimId);
    }

    get hasClaims() {
        return this.claims.length > 0;
    }

    get showEmpty() {
        return !this.isLoading && !this.errorMessage && !this.hasClaims;
    }

    get hasError() {
        return Boolean(this.errorMessage);
    }

    get saveLabel() {
        return this.isLoading ? savingText : saveText;
    }

    async initialize() {
        this.isLoading = true;
        this.errorMessage = '';
        try {
            const options = await getOptions();
            this.submissionStatuses = options.submissionStatuses || [];
            this.progressStatuses = options.progressStatuses || [];
            this.decisionOptions = options.decisions || [];
            if (this.recordId) {
                this.selectedClaimId = this.recordId;
                await this.loadClaim(this.recordId);
            } else {
                await this.loadWorklist();
            }
        } catch (error) {
            this.errorMessage = error?.body?.message || loadErrorText;
        } finally {
            this.isLoading = false;
        }
    }

    async loadWorklist() {
        const worklist = await getClaimWorklist();
        this.claims = worklist.map((claim) => ({
            ...claim,
            decisionLabel: claim.decisionLabel || noDecisionText
        }));
    }

    async loadClaim(caseId) {
        const claim = await getFollowUp({ caseId });
        this.selectedClaim = { ...claim, decisionLabel: claim.decisionLabel || noDecisionText };
        this.draft = {
            caseId,
            submissionStatusCode: claim.submissionStatusCode || '',
            progressStatusCode: claim.progressStatusCode || '',
            decisionCode: claim.decisionCode || '',
            submittedOn: claim.submittedOn || null,
            submissionReference: claim.submissionReference || '',
            submissionNotes: claim.submissionNotes || '',
            responseDate: claim.responseDate || null,
            responseSummary: claim.responseSummary || '',
            nextFollowUpDate: claim.nextFollowUpDate || null,
            followUpAction: claim.followUpAction || ''
        };
    }

    async handleOpenClaim(event) {
        const caseId = event.currentTarget.dataset.caseId;
        if (!caseId) {
            return;
        }
        this.selectedClaimId = caseId;
        this.isLoading = true;
        this.errorMessage = '';
        try {
            await this.loadClaim(caseId);
        } catch (error) {
            this.errorMessage = error?.body?.message || loadErrorText;
            this.selectedClaimId = null;
        } finally {
            this.isLoading = false;
        }
    }

    handleInput(event) {
        const fieldName = event.target.name || event.currentTarget.name;
        this.draft = { ...this.draft, [fieldName]: event.detail.value };
    }

    async handleSave() {
        this.isLoading = true;
        this.errorMessage = '';
        try {
            await saveFollowUp({ ...this.draft });
            const caseId = this.recordId || this.selectedClaimId;
            await this.loadClaim(caseId);
            if (!this.recordId) {
                await this.loadWorklist();
            }
            this.dispatchEvent(new ShowToastEvent({ title: titleText, message: savedText, variant: 'success' }));
        } catch (error) {
            this.errorMessage = error?.body?.message || loadErrorText;
        } finally {
            this.isLoading = false;
        }
    }

    async handleRefresh() {
        this.isLoading = true;
        this.errorMessage = '';
        try {
            await this.loadWorklist();
        } catch (error) {
            this.errorMessage = error?.body?.message || loadErrorText;
        } finally {
            this.isLoading = false;
        }
    }

    handleBack() {
        this.selectedClaimId = null;
        this.selectedClaim = null;
        this.draft = this.emptyDraft();
        this.errorMessage = '';
    }

    emptyDraft() {
        return {
            caseId: null,
            submissionStatusCode: '',
            progressStatusCode: '',
            decisionCode: '',
            submittedOn: null,
            submissionReference: '',
            submissionNotes: '',
            responseDate: null,
            responseSummary: '',
            nextFollowUpDate: null,
            followUpAction: ''
        };
    }
}
