import {z} from 'zod';
const whole=z.number().int().min(0).max(999999999999),reason=z.string().trim().min(5).max(300);
const sequence=z.string().regex(/^\d{1,19}$/).refine(v=>BigInt(v)<=9223372036854775807n);
const base={organizationId:z.uuid(),branchId:z.uuid()};
export const countLine=z.object({variantId:z.uuid(),countedQuantity:whole,expectedQuantity:whole,expectedSequence:sequence}).strict().refine(v=>Math.abs(v.countedQuantity-v.expectedQuantity)<=1000000);
export const inventoryInput=z.discriminatedUnion('operation',[
 z.object({...base,operation:z.literal('count'),countId:z.uuid(),reason,lines:z.array(countLine).min(1).max(25).refine(v=>new Set(v.map(l=>l.variantId)).size===v.length)}).strict(),
 z.object({...base,operation:z.literal('preview'),csv:z.string().min(1).max(32000)}).strict(),
 z.object({...base,operation:z.literal('setting'),requestId:z.uuid(),variantId:z.uuid().nullable(),threshold:whole.nullable(),requiresApproval:z.boolean().nullable(),version:z.number().int().min(0).max(2147483646),reason}).strict().refine(v=>v.variantId===null?v.requiresApproval!==null&&v.threshold===null:v.requiresApproval===null&&v.threshold!==null),
 z.object({organizationId:z.uuid(),operation:z.literal('decision'),countId:z.uuid(),requestId:z.uuid(),decision:z.enum(['approve','reject']),reason}).strict()
]);
export type InventoryInput=z.infer<typeof inventoryInput>;
export type PositionRow={branchId:string;branch:string;archived:boolean;variantId:string;name:string;sku:string|null;size:string;color:string;active:boolean;quantity:number;expectedSequence:string;threshold:number|null;thresholdVersion:number;low:boolean;transitOut:number;transitIn:number;valuePaisa?:string;estimated?:boolean;needsReconciliation?:boolean};
export type PositionReport={rows:PositionRow[];total:number;onHandUnits:string;timezone:string;asOf:string};
export type MovementRow={variantId:string;name:string;sku:string|null;size:string;color:string;opening:string;incoming:string;outgoing:string;closing:string;current:string;movements:number;adjustments:string;transfers:string;reconciled:boolean};
export type MovementReport={branch:string;branchId:string;rows:MovementRow[];total:number;timezone:string;from:string;until:string;asOf:string};
export type CountDetail={id:string;branchId:string;branch:string;actorId:string;reason:string;createdAt:string;state:'pending'|'approve'|'reject';decisionReason:string|null;decidedAt:string|null;decidedBy:string|null;documentId:string|null;lines:{variantId:string;name:string;sku:string|null;size:string;color:string;expectedQuantity:number;countedQuantity:number;expectedSequence:string;variance:number}[]};
export type PreviewRow={row:number;sku:string;error:string|null;variantId?:string;name?:string;size?:string;color?:string;countedQuantity?:number;expectedQuantity?:number;expectedSequence?:string};
export function parseCountCsv(input:string):{rows:{sku:string;countedQuantity:string}[];errors:{row:number;error:string}[]}{
 const records:string[][]=[];let row:string[]=[],cell='',quoted=false,closed=false;const errors:{row:number;error:string}[]=[];
 const text=input.replace(/^\uFEFF/,'');
 function endCell(){row.push(cell);cell='';closed=false;}
 function endRow(){const present=closed||row.length>0||cell.trim()!=='';endCell();if(present)records.push(row);row=[];}
 for(let i=0;i<text.length;i++){
  const c=text[i];
  if(quoted){if(c==='"'){if(text[i+1]==='"'){cell+='"';i++;}else{quoted=false;closed=true;}}else cell+=c;continue;}
  if(c==='"'){if(cell!==''||closed){errors.push({row:records.length+1,error:'Unexpected quote in CSV field.'});break;}quoted=true;}
  else if(c===',')endCell();
  else if(c==='\r'||c==='\n'){endRow();if(c==='\r'&&text[i+1]==='\n')i++;}
  else if(closed){errors.push({row:records.length+1,error:'Unexpected text after closing quote.'});break;}
  else cell+=c;
 }
 if(quoted)errors.push({row:records.length+1,error:'Unclosed quoted CSV field.'});
 if(cell!==''||row.length||closed)endRow();
 const header=records.shift()?.map(v=>v.trim());
 if(!header||header.length!==2||header[0]!=='sku'||header[1]!=='countedQuantity')errors.push({row:1,error:'Use exactly these headers: sku,countedQuantity.'});
 if(records.length<1||records.length>25)errors.push({row:1,error:'Import 1–25 data rows at a time. No rows will be skipped or partially imported.'});
 const seen=new Set<string>();const rows=records.map((r,i)=>{const sku=(r[0]||'').trim().toUpperCase(),n=(r[1]||'').trim();if(r.length!==2)errors.push({row:i+2,error:'Expected exactly two columns.'});if(!sku)errors.push({row:i+2,error:'SKU is required.'});if(seen.has(sku))errors.push({row:i+2,error:'Duplicate SKU.'});seen.add(sku);if(!/^\d{1,12}$/.test(n))errors.push({row:i+2,error:'Count must be a whole number from 0 to 999999999999.'});return {sku,countedQuantity:n};});
 return {rows,errors};
}
export function inventoryCsv(headers:string[],rows:(string|number|boolean|null|undefined)[][]){const cell=(v:typeof rows[number][number])=>{let t=v==null?'':String(v);if(/^[\s\u0000-\u001f]*[=+@-]/.test(t))t="'"+t;return '"'+t.replaceAll('"','""')+'"';};return '\uFEFF'+[headers,...rows].map(row=>row.map(cell).join(',')).join('\r\n')+'\r\n';}
export function positionCsv(report:PositionReport,owner:boolean){return inventoryCsv(['As of UTC','Timezone','Branch','Archived branch','Variant ID','SKU','Product','Size','Color','Active','On hand','Low threshold','Low stock','In transit out (unavailable)','In transit in (unavailable)',...(owner?['Carrying value paisa','Estimated','Needs reconciliation']:[])],report.rows.map(r=>[report.asOf,report.timezone,r.branch,r.archived,r.variantId,r.sku,r.name,r.size,r.color,r.active,r.quantity,r.threshold,r.low,r.transitOut,r.transitIn,...(owner?[r.valuePaisa,r.estimated,r.needsReconciliation]:[])]));}
export function movementCsv(report:MovementReport){return inventoryCsv(['As of UTC','Timezone','Branch','Branch ID','From','Through','Variant ID','SKU','Product','Size','Color','Opening','Incoming','Outgoing','Closing','Current','Movement count','Net adjustments','Net transfers','Reconciled'],report.rows.map(r=>[report.asOf,report.timezone,report.branch,report.branchId,report.from,report.until,r.variantId,r.sku,r.name,r.size,r.color,r.opening,r.incoming,r.outgoing,r.closing,r.current,r.movements,r.adjustments,r.transfers,r.reconciled]));}
