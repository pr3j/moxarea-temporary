export type Value = string | number | null;
export type Row = Record<string, Value>;

/** One entry of the expert-duty chain on a case: n=0 is the initial duty, n>0 are supplementary opinions. */
export interface Duty {
  n: number;
  text: string;
  at?: string;
}

export interface CaseRow extends Row {
  id: string;
  archive_no: string;
  branch: string;
  notified_on: string;
  duty: string | null;
  description: string | null;
  expert_type: string;
  expert_names: string; // JSON array of expert names (panel of experts)
  parties: string | null;
  party_contacts: string; // JSON array of {name, phone}
  phone: string | null;
  location: string | null;
  fee_status: string;
  status: string;
  branch_of: string | null;
  notice_count: number;
  urgent_open: number;
  overdue_count: number;
  due_soon: number;
  action_count: number;
  supplementary_count: number;
  payment_count: number;
  branch_count: number;
}

export interface CaseStats {
  total: number;
  open: number;
  urgent: number;
  overdue: number;
  noAction: number;
  unpaid: number;
  done: number;
  visit: number;
  supplementary: number;
}

export interface CasePage {
  rows: CaseRow[];
  total: number;
}
