import type {Instrumentation} from 'next';
export const onRequestError: Instrumentation.onRequestError=async(_error,_request,context)=>{
  const {reportFault}=await import('./lib/operations-server');
  await reportFault(context.routeType);
};
