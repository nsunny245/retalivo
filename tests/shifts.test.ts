import test from 'node:test';
import assert from 'node:assert/strict';
import {shiftInput,minuteOfDay,dayInZone,nextDay,clockLabel} from '../lib/shifts.ts';
const id='10000000-0000-4000-8000-000000000001';
const shift={action:'create',organizationId:id,branchId:id,name:'Night counter',start:1320,end:360,restDays:[7],grace:10,cutoff:60,early:60,breakStart:120,breakEnd:150,breakPaid:false};
test('shift validation accepts overnight breaks and rejects impossible windows or spoofed timezone',()=>{
 assert.equal(shiftInput.safeParse(shift).success,true);
 for(const fields of [{start:1320,end:1320},{breakStart:120,breakEnd:null},{breakStart:1000,breakEnd:1030},{restDays:[1,1]},{restDays:[0]},{grace:-1},{timezone:'UTC'}])assert.equal(shiftInput.safeParse({...shift,...fields}).success,false,JSON.stringify(fields));
 assert.equal(shiftInput.safeParse({...shift,breakStart:null,breakEnd:null}).success,true);
});
test('schedule dates and clock labels use explicit organization timezone across midnight and leap days',()=>{
 assert.equal(minuteOfDay('22:30'),1350);assert.ok(Number.isNaN(minuteOfDay('24:00')));assert.equal(clockLabel(15),'00:15');
 assert.equal(dayInZone(new Date('2026-12-10T20:00:00Z'),'Asia/Karachi'),'2026-12-11');assert.equal(nextDay('2028-02-28'),'2028-02-29');assert.equal(nextDay('2026-12-31'),'2027-01-01');
 assert.equal(shiftInput.safeParse({action:'assign',organizationId:id,branchId:id,employeeId:id,templateId:id,startDate:'2026-12-12',endDate:'2026-12-11',reason:'Test reason'}).success,false);
});
