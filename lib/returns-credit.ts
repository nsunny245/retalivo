import {z} from 'zod';
const money=z.number().int().min(0).max(999999999999),reason=z.string().trim().min(5).max(300),method=z.enum(['cash','card','bank_transfer']);
export const returnLines=z.array(z.object({saleLineId:z.uuid(),restock:z.number().int().min(0).max(1000000),damaged:z.number().int().min(0).max(1000000),discarded:z.number().int().min(0).max(1000000)}).strict().refine(v=>v.restock+v.damaged+v.discarded>=1&&v.restock+v.damaged+v.discarded<=1000000)).min(1).max(25).refine(v=>new Set(v.map(l=>l.saleLineId)).size===v.length);
export const posActionInput=z.discriminatedUnion('operation',[
 z.object({operation:z.literal('customer'),organizationId:z.uuid(),branchId:z.uuid(),id:z.uuid(),name:z.string().trim().min(2).max(120),reference:z.string().trim().min(1).max(80),reason}).strict(),
 z.object({operation:z.literal('quote'),organizationId:z.uuid(),saleId:z.uuid(),lines:returnLines}).strict(),
 z.object({operation:z.literal('return'),organizationId:z.uuid(),saleId:z.uuid(),id:z.uuid(),lines:returnLines,expectedRefundPaisa:money,expectedCreditPaisa:money,method:z.enum(['none','cash','card','bank_transfer']),reference:z.string().trim().max(80),reason}).strict().refine(v=>v.expectedRefundPaisa===0?v.method==='none':v.method!=='none'),
 z.object({operation:z.literal('payment'),organizationId:z.uuid(),saleId:z.uuid(),id:z.uuid(),amountPaisa:money.refine(v=>v>0),method,reference:z.string().trim().max(80),reason}).strict()
]);
export type PosAction=z.infer<typeof posActionInput>;
export type SaleAccount={originalPaisa:string;returnedPaisa:string;netPaisa:string;paidPaisa:string;outstandingPaisa:string;refundedPaisa:string;isCredit:boolean;reconciled:boolean;legacy:boolean;customerId:string|null};
export type ReturnQuote={returnPaisa:string;creditAppliedPaisa:string;refundPaisa:string;lines:{saleLineId:string;name:string;sku:string|null;quantity:number;restock:number;damaged:number;discarded:number;valuePaisa:string}[]};
export type InvoiceActivity={account:SaleAccount;canManage:boolean;lines:{saleLineId:string;name:string;sku:string|null;size:string;color:string;quantity:number;returned:number;remaining:number;netPaisa:string}[];returns:{id:string;postedAt:string;reason:string;actorId:string;valuePaisa:string;creditPaisa:string;refundPaisa:string;method:string;reference:string;lines:{saleLineId:string;quantity:number;restock:number;damaged:number;discarded:number;valuePaisa:string}[]}[];payments:{id:string;postedAt:string;amountPaisa:string;method:string;reference:string;reason:string;actorId:string}[];returnTotal:number;paymentTotal:number};
export type CreditCustomer={id:string;name:string;reference:string;outstandingPaisa:string;invoiceCount:number};
export type CustomerDetail={id:string;name:string;reference:string;branchId:string;branch:string;outstandingPaisa:string;invoices:{id:string;invoice:string;postedAt:string;account:SaleAccount}[];total:number};
