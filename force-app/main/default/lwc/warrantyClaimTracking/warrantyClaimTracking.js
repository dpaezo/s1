import { LightningElement, wire } from 'lwc';
import { refreshApex } from '@salesforce/apex';
import getMyClaimStatuses from '@salesforce/apex/WarrantyClaimController.getMyClaimStatuses';
import titleLabel from '@salesforce/label/c.Warranty_Claim_Tracking_Title';
import descriptionLabel from '@salesforce/label/c.Warranty_Claim_Tracking_Description';
import simulationBannerLabel from '@salesforce/label/c.Warranty_Claim_Tracking_Simulation_Banner';
import loadErrorLabel from '@salesforce/label/c.Warranty_Claim_Tracking_Load_Error';
import emptyLabel from '@salesforce/label/c.Warranty_Claim_Tracking_Empty';
import statusLabel from '@salesforce/label/c.Warranty_Claim_Tracking_Status';
import decisionLabel from '@salesforce/label/c.Warranty_Claim_Tracking_Decision';
import decisionPendingLabel from '@salesforce/label/c.Warranty_Claim_Tracking_Decision_Pending';
import refreshLabel from '@salesforce/label/c.Warranty_Claim_Tracking_Refresh';

export default class WarrantyClaimTracking extends LightningElement {
    claims = [];
    errorMessage = '';
    isLoading = true;
    wiredClaimsResult;

    labels = {
        title: titleLabel,
        description: descriptionLabel,
        simulationBanner: simulationBannerLabel,
        empty: emptyLabel,
        status: statusLabel,
        decision: decisionLabel,
        refresh: refreshLabel
    };

    @wire(getMyClaimStatuses)
    wiredClaims(result) {
        this.wiredClaimsResult = result;
        const { data, error } = result;
        if (data) {
            this.claims = data.map((claim) => ({
                ...claim,
                decisionText: claim.decisionLabel || decisionPendingLabel
            }));
            this.errorMessage = '';
            this.isLoading = false;
        } else if (error) {
            this.claims = [];
            this.errorMessage = error?.body?.message || loadErrorLabel;
            this.isLoading = false;
        }
    }

    get hasClaims() {
        return this.claims.length > 0;
    }

    get hasError() {
        return Boolean(this.errorMessage);
    }

    get showEmpty() {
        return !this.isLoading && !this.hasError && !this.hasClaims;
    }

    async handleRefresh() {
        if (!this.wiredClaimsResult) {
            return;
        }
        this.isLoading = true;
        try {
            await refreshApex(this.wiredClaimsResult);
        } finally {
            this.isLoading = false;
        }
    }
}
