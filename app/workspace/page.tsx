import {Suspense} from 'react';
import {Workspace} from '@/components/workspace';
export const metadata={title:'Interactive retail demo',robots:{index:false,follow:false}};
export default function Page(){return <Suspense fallback={<p>Loading workspace…</p>}><Workspace/></Suspense>}
