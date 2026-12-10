import {z} from 'zod';
export const stockKinds={opening:'Opening stock',receipt:'Purchase receipt',sale:'Sale',return:'Return',adjustment:'Adjustment',transfer:'Transfer'} as const;
export const stockInput=z.object({organizationId:z.uuid(),branchId:z.uuid(),documentId:z.uuid(),kind:z.enum(['opening','adjustment']),reason:z.string().trim().min(5).max(300),lines:z.array(z.object({variantId:z.uuid(),quantity:z.number().int().min(-1000000).max(1000000).refine(v=>v!==0),expectedQuantity:z.number().int().min(0).max(999999999999)}).strict()).min(1).max(25)}).strict().superRefine((v,ctx)=>{if(new Set(v.lines.map(l=>l.variantId)).size!==v.lines.length||v.kind==='opening'&&v.lines.some(l=>l.quantity<1||l.expectedQuantity!==0))ctx.addIssue({code:'custom',message:'Opening stock needs positive quantities and empty balances; variants must be unique.'});});
export type StockInput=z.infer<typeof stockInput>;
export const historyFilters=z.object({from:z.iso.date(),until:z.iso.date(),kind:z.enum(['','opening','receipt','sale','return','adjustment','transfer']),page:z.coerce.number().int().min(1).max(100000)}).refine(v=>v.from>='2000-01-01'&&v.until<='2100-12-31'&&v.until>=v.from&&(Date.parse(v.until)-Date.parse(v.from))/86400000<=365);
export type StockVariant={id:string;styleId:string;name:string;sku:string|null;size:string;color:string;active:boolean;quantity:number;movementCount:number};
export type StockMovement={id:string;documentId:string|null;reference:string;variantId:string;name:string;sku:string|null;size:string;color:string;kind:keyof typeof stockKinds;quantity:number;balanceAfter:number|null;reason:string|null;actorId:string|null;postedAt:string;snapshotSource:string};
export type StockHistory={rows:StockMovement[];total:number;timezone:string;asOf:string;opening:number|null;closing:number|null;current:number|null};
export function variantLabel(v:StockVariant){return [v.name,[v.size,v.color].filter(Boolean).join(' / '),v.sku].filter(Boolean).join(' · ');}

export function definitiveStockFailure(status:number,code:string|undefined,wasUncertain:boolean){return status>=400&&status<500&&(!wasUncertain||(status===400&&['22023','23505','23514'].includes(code||'')));}
