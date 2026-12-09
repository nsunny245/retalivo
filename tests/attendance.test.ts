import test from 'node:test';
import assert from 'node:assert/strict';
import {attendanceInput,kioskInput,attendanceTime,kioskCookieOptions} from '../lib/attendance.ts';
const id='10000000-0000-4000-8000-000000000001';
test('attendance input rejects client timestamps, short PINs, missing reasons and unsupported actions',()=>{
 assert.equal(attendanceInput.safeParse({action:'manual',organizationId:id,branchId:id,employeeId:id,kind:'check_in',requestId:id,reason:'Supervised entry'}).success,true);
 assert.equal(attendanceInput.safeParse({action:'manual',organizationId:id,branchId:id,employeeId:id,kind:'check_in',requestId:id,reason:'Supervised entry',occurredAt:'2020-01-01'}).success,false);
 for(const pin of ['123','abcdef','1234567890123'])assert.equal(kioskInput.safeParse({employeeCode:'EMP-01',pin,kind:'check_in',requestId:id}).success,false);
 assert.equal(attendanceInput.safeParse({action:'pin',organizationId:id,employeeId:id,pin:'123456',reason:''}).success,false);
 assert.equal(attendanceInput.safeParse({action:'payroll'}).success,false);
});
test('kiosk request is branchless and time display uses organization timezone',()=>{
 const request={employeeCode:'emp-01',pin:'123456',kind:'check_out',requestId:id};
 assert.equal(kioskInput.parse(request).employeeCode,'EMP-01');
 assert.equal(kioskInput.safeParse({...request,branchId:id}).success,false);
 assert.match(attendanceTime('2026-12-10T20:00:00Z','Asia/Karachi'),/11/);
 assert.equal(kioskCookieOptions.httpOnly,true);assert.equal(kioskCookieOptions.sameSite,'strict');
});
