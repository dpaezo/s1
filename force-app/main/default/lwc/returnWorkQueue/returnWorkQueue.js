import { LightningElement } from 'lwc';
import getWorkItems from '@salesforce/apex/ReturnWorkQueueController.getWorkItems';
import decide from '@salesforce/apex/ReturnWorkQueueController.decide';
import titleLabel from '@salesforce/label/c.Return_Work_Queue_Title';
import descriptionLabel from '@salesforce/label/c.Return_Work_Queue_Description';
import branchLabel from '@salesforce/label/c.Return_Work_Queue_Branch_Filter';
import ageLabel from '@salesforce/label/c.Return_Work_Queue_Age_Filter';
import allAgesLabel from '@salesforce/label/c.Return_Work_Queue_All_Ages';
import allBranchesLabel from '@salesforce/label/c.Return_Work_Queue_All_Branches';
import refreshLabel from '@salesforce/label/c.Return_Rma_Simulation_Refresh';
import overdueLabel from '@salesforce/label/c.Return_Work_Queue_Overdue';
import noBranchLabel from '@salesforce/label/c.Return_Work_Queue_No_Branch';
import overdueOnlyLabel from '@salesforce/label/c.Return_Work_Queue_Overdue_Only';
import returnLabel from '@salesforce/label/c.Return_Work_Queue_Return';
import statusLabel from '@salesforce/label/c.Return_Work_Queue_Status';
import branchColumnLabel from '@salesforce/label/c.Return_Work_Queue_Branch';
import ageColumnLabel from '@salesforce/label/c.Return_Work_Queue_Age';
import approvalLabel from '@salesforce/label/c.Return_Work_Queue_Approval';
import valueLabel from '@salesforce/label/c.Return_Work_Queue_Value';
import reasonLabel from '@salesforce/label/c.Return_Work_Queue_Decision_Reason';
import approveLabel from '@salesforce/label/c.Return_Work_Queue_Approve';
import rejectLabel from '@salesforce/label/c.Return_Work_Queue_Reject';
import emptyLabel from '@salesforce/label/c.Return_Work_Queue_Empty';
import errorLabel from '@salesforce/label/c.Return_Work_Queue_Error';

export default class ReturnWorkQueue extends LightningElement {
    rows = [];
    branches = [];
    branchFilter = '';
    ageFilter = 'ALL';
    loading = false;
    errorMessage = '';
    requestSequence = 0;
    title = titleLabel;
    description = descriptionLabel;
    refreshLabel = refreshLabel;
    overdueLabel = overdueLabel;
    noBranchLabel = noBranchLabel;
    branchLabel = branchLabel;
    ageLabel = ageLabel;
    returnLabel = returnLabel;
    statusLabel = statusLabel;
    branchColumnLabel = branchColumnLabel;
    ageColumnLabel = ageColumnLabel;
    approvalLabel = approvalLabel;
    valueLabel = valueLabel;
    reasonLabel = reasonLabel;
    approveLabel = approveLabel;
    rejectLabel = rejectLabel;
    emptyLabel = emptyLabel;

    connectedCallback() {
        this.refresh();
    }

    get branchOptions() {
        return [{ label: allBranchesLabel, value: '' }, ...this.branches.map((branch) => ({ label: branch.label, value: branch.value }))];
    }

    get ageOptions() {
        return [
            { label: allAgesLabel, value: 'ALL' },
            { label: overdueOnlyLabel, value: 'OVER_10_DAYS' }
        ];
    }

    get hasRows() {
        return this.rows.length > 0;
    }

    async refresh() {
        const requestSequence = ++this.requestSequence;
        this.loading = true;
        this.errorMessage = '';
        try {
            const data = await getWorkItems({ branchId: this.branchFilter || null, ageFilter: this.ageFilter });
            if (requestSequence !== this.requestSequence) {
                return;
            }
            const branchMap = new Map();
            this.rows = (data || []).map((row) => {
                (row.branches || []).forEach((branch) => branchMap.set(branch.id, branch.name || branch.id));
                return { ...row, reason: '', value: row.requestedValue, branchDisplay: row.branchNames || noBranchLabel };
            });
            if (!this.branchFilter && this.ageFilter === 'ALL') {
                this.branches = [...branchMap.entries()]
                    .map(([value, label]) => ({ value, label }))
                    .sort((left, right) => left.label.localeCompare(right.label));
            }
        } catch (error) {
            if (requestSequence === this.requestSequence) {
                this.rows = [];
                this.errorMessage = errorLabel;
            }
        } finally {
            if (requestSequence === this.requestSequence) {
                this.loading = false;
            }
        }
    }

    handleBranchChange(event) {
        this.branchFilter = event.detail.value;
        this.refresh();
    }

    handleAgeChange(event) {
        this.ageFilter = event.detail.value;
        this.refresh();
    }

    handleReasonChange(event) {
        const rowId = event.target.dataset.id;
        this.rows = this.rows.map((row) => row.id === rowId ? { ...row, reason: event.detail.value } : row);
    }

    async handleDecision(event) {
        const rowId = event.currentTarget.dataset.id;
        const decision = event.currentTarget.dataset.decision;
        const row = this.rows.find((item) => item.id === rowId);
        this.loading = true;
        this.errorMessage = '';
        try {
            await decide({ requestId: rowId, decision, reason: row?.reason || '' });
            await this.refresh();
        } catch (error) {
            this.errorMessage = error?.body?.message || errorLabel;
        } finally {
            this.loading = false;
        }
    }
}
