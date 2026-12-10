import {z} from 'zod';
const identifier=z.string().trim().max(80).regex(/^$|^[a-zA-Z0-9][a-zA-Z0-9._/-]*$/).transform(v=>v.toUpperCase());
const reason=z.string().trim().min(5).max(300);
export const catalogInput=z.discriminatedUnion('action',[
 z.object({action:z.literal('style'),organizationId:z.uuid(),id:z.uuid(),version:z.number().int().min(0),name:z.string().trim().min(2).max(120),category:z.string().trim().max(80),active:z.boolean(),reason}).strict(),
 z.object({action:z.literal('variant'),organizationId:z.uuid(),styleId:z.uuid(),id:z.uuid(),version:z.number().int().min(0),sku:identifier,barcode:identifier,size:z.string().trim().max(50),color:z.string().trim().max(50),pricePaisa:z.number().int().min(1).max(99999999999),costPaisa:z.number().int().min(0).max(99999999999),active:z.boolean(),reason}).strict(),
]);
export function parsePaisa(value:string){if(!/^\d{1,9}(\.\d{1,2})?$/.test(value))return NaN;const [whole,fraction='']=value.split('.');return Number(whole)*100+Number(fraction.padEnd(2,'0'));}
export function priceInput(paisa:number){return (paisa/100).toFixed(2);}
export function catalogMoney(paisa:number){return new Intl.NumberFormat('en-PK',{style:'currency',currency:'PKR',minimumFractionDigits:2,maximumFractionDigits:2}).format(paisa/100);}
export type CatalogStyle={id:string;name:string;category:string;active:boolean;version:number};
export type CatalogVariant={id:string;style_id:string;sku:string|null;barcode:string|null;size:string;color:string;price_paisa:number;active:boolean;version:number};
export type CatalogStock={variantId:string;branchId:string;branchName:string;quantity:number};
export type CatalogCard={id:string;name:string;category:string;active:boolean;variantCount:number;activeVariants:number;minPrice:number|null;maxPrice:number|null};
