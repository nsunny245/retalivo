import Link from 'next/link';
import {notFound} from 'next/navigation';
import {catalogContext} from '@/lib/catalog-access';
import {TransferActions,TransferRecord} from '@/components/transfers';
import type {TransferDetail} from '@/lib/transfers';
export default async function Page({params,searchParams}:{params:Promise<{id:string}>;searchParams:Promise<{org?:string}>}){
 const {id}=await params,p=await searchParams,c=await catalogContext(p.org);
 const result=await c.client.rpc('inventory_transfer_detail',{org:c.org,transfer:id});if(result.error?.code==='42501'||result.error?.code==='22P02')notFound();if(result.error)throw Error('Unable to load transfer.');
 const detail=result.data as TransferDetail,branch=detail.state==='in_transit'?detail.destinationId:detail.sourceId;
 const write=await c.client.rpc('can_operate_transfers',{org:c.org,branch});
 return <main id="main" className="container live-body receiving-page"><nav className="organization-tabs"><Link href={`/app/transfers?org=${c.org}`}>← All transfers</Link><Link href={`/app/stock?org=${c.org}`}>Stock ledger</Link></nav><div className="live-heading"><div><span className="eyebrow light">BRANCH TRANSFER</span><h1>{detail.state==='in_transit'?'Between branches. Still in view.':'A clear record of the journey.'}</h1><p>Goods, branch confirmations and discrepancies retained together.</p></div></div><TransferRecord detail={detail} timezone={c.timezone} owner={c.owner}/><TransferActions key={detail.state} org={c.org} userId={c.userId} detail={detail} writable={write.data===true}/></main>;
}
