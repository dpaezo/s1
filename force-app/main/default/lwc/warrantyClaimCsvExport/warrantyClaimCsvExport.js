import { LightningElement, api } from 'lwc';
import prepareCsv from '@salesforce/apex/WarrantyClaimCsvService.prepareCsv';
import titleLabel from '@salesforce/label/c.Warranty_Claim_Csv_Title';
import instructionsLabel from '@salesforce/label/c.Warranty_Claim_Csv_Instructions';
import prepareLabel from '@salesforce/label/c.Warranty_Claim_Csv_Prepare';
import preparingLabel from '@salesforce/label/c.Warranty_Claim_Csv_Preparing';
import downloadLabel from '@salesforce/label/c.Warranty_Claim_Csv_Download';
import successLabel from '@salesforce/label/c.Warranty_Claim_Csv_Ready';
import failureLabel from '@salesforce/label/c.Warranty_Claim_Csv_Failed';

export default class WarrantyClaimCsvExport extends LightningElement {
    @api recordId;
    isLoading = false;
    errorMessage = '';
    successMessage = '';
    fileName = '';
    downloadUrl = '';

    title = titleLabel;
    instructions = instructionsLabel;
    downloadText = downloadLabel;

    get actionLabel() {
        return this.isLoading ? preparingLabel : prepareLabel;
    }

    get hasError() {
        return Boolean(this.errorMessage);
    }

    get hasSuccess() {
        return Boolean(this.successMessage);
    }

    get canDownload() {
        return Boolean(this.downloadUrl && this.fileName);
    }

    async handlePrepare() {
        this.errorMessage = '';
        this.successMessage = '';
        this.isLoading = true;
        try {
            const result = await prepareCsv({ caseId: this.recordId });
            if (this.downloadUrl) {
                URL.revokeObjectURL(this.downloadUrl);
            }
            this.fileName = result.fileName;
            this.downloadUrl = URL.createObjectURL(new Blob([result.csvContent], {
                type: 'text/csv;charset=utf-8'
            }));
            this.successMessage = successLabel;
        } catch (error) {
            this.errorMessage = error?.body?.message || failureLabel;
            this.fileName = '';
            this.downloadUrl = '';
        } finally {
            this.isLoading = false;
        }
    }

    disconnectedCallback() {
        if (this.downloadUrl) {
            URL.revokeObjectURL(this.downloadUrl);
        }
    }
}
