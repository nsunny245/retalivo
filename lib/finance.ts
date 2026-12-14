import {z} from 'zod';
export const expenseCategories=['rent','utilities','supplies','transport','maintenance','staff','other'] as const;
const money=z.number().int().min(0).max(999999999999),reason=z.string().trim().min(5).max(300);
export const financeDate=z.iso.date().refine(d=>d>='2000-01-01');
const common={organizationId:z.uuid(),branchId:z.uuid(),id:z.uuid(),reason};
export const financeInput=z.discriminatedUnion('operation',[
 z.object({...common,operation:z.literal('expense'),category:z.enum(expenseCategories),date:financeDate,amountPaisa:money.refine(n=>n>0),method:z.enum(['cash','card','bank_transfer']),reference:z.string().trim().max(80),reversalOf:z.uuid().nullable()}).strict(),
 z.object({...common,operation:z.literal('count'),date:financeDate,openingPaisa:money,countedPaisa:money,revision:z.string().regex(/^[a-f0-9]{32}$/)}).strict()
]);
export type FinanceInput=z.infer<typeof financeInput>;
export type Expense={id:string;category:typeof expenseCategories[number];date:string;amountPaisa:string;method:'cash'|'card'|'bank_transfer';reference:string;reason:string;actorId:string;postedAt:string;reverses:string|null;reversedBy:string|null};
export type CashCount={id:string;openingPaisa:string;countedPaisa:string;activityPaisa:string;expectedPaisa:string;differencePaisa:string;reason:string;actorId:string;postedAt:string};
export type BranchFinance={cash:{salesPaisa:string;collectionsPaisa:string;refundsPaisa:string;expensesPaisa:string;reversalsPaisa:string;activityPaisa:string;eventCount:number;revision:string};expenses:Expense[];expenseTotal:number;netExpensesPaisa:string;counts:CashCount[];countTotal:number;latestCountId:string|null;countStale:boolean;legacyInvoicesExcluded:number;canManage:boolean};
export function cashExpected(opening:string,activity:string,counted:string){const expected=BigInt(opening)+BigInt(activity);return {expected,difference:BigInt(counted)-expected};}
