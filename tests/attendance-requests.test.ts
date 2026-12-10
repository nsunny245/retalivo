import test from 'node:test';
import assert from 'node:assert/strict';
import {attendanceRequestInput,localInputValue} from '../lib/attendance-requests.ts';
const id='10000000-0000-4000-8000-000000000001';
const correction={action:'submit',kind:'correction',organizationId:id,branchId:id,employeeId:id,targetRecordId:id,voidRecord:false,localIn:'2026-12-09T09:00',localOut:'2026-12-09T17:00',clientKey:id,reason:'Forgot to check out'};
test('requests validate local dates, reasons, void rules and reject supplied decisions/identity',()=>{
 assert.equal(attendanceRequestInput.safeParse(correction).success,true);
 for(const change of [{localIn:'2026-02-30T09:00'},{localOut:'2026-12-09T08:00'},{reason:'no'},{status:'approved'},{requestedBy:id},{localIn:'2026-12-09T09:00Z'}])assert.equal(attendanceRequestInput.safeParse({...correction,...change}).success,false);
 assert.equal(attendanceRequestInput.safeParse({...correction,voidRecord:true,localIn:null,localOut:null}).success,true);
 assert.equal(attendanceRequestInput.safeParse({...correction,targetRecordId:null,voidRecord:true,localIn:null,localOut:null}).success,false);
});
test('leave ranges, review actions and organization-timezone input formatting remain explicit',()=>{
 const leave={action:'submit',kind:'leave',organizationId:id,branchId:id,employeeId:id,firstDay:'2026-12-10',lastDay:'2026-12-11',category:'personal',clientKey:id,reason:'Family appointment'};
 assert.equal(attendanceRequestInput.safeParse(leave).success,true);
 assert.equal(attendanceRequestInput.safeParse({...leave,lastDay:'2026-12-09'}).success,false);
 assert.equal(attendanceRequestInput.safeParse({...leave,paid:true}).success,false);
 assert.equal(attendanceRequestInput.safeParse({action:'decide',requestId:id,decision:'approved',reason:'Reviewed against the raw events'}).success,true);
 assert.equal(localInputValue('2026-12-09T20:00:00Z','Asia/Karachi'),'2026-12-10T01:00');
 assert.equal(localInputValue(null,'Asia/Karachi'),'');
});
