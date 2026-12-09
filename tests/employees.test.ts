import test from 'node:test';
import assert from 'node:assert/strict';
import {employeeInput,salaryPaisa} from '../lib/employees.ts';
const valid={organizationId:'10000000-0000-4000-8000-000000000001',employeeId:null,expectedVersion:null,code:'emp-01',name:'Fixture Employee',contact:'',role:'employee',branchId:'10000000-0000-4000-8000-000000000002',joinDate:'2026-12-10',status:'active',salary:'1234.56',reason:''};
test('salary uses exact integer paisa and distinguishes zero from unrecorded',()=>{
 assert.equal(salaryPaisa(''),null);assert.equal(salaryPaisa('0'),0);assert.equal(salaryPaisa('1234.56'),123456);assert.equal(salaryPaisa('9.1'),910);
});
test('employee boundary rejects invalid date, salary precision, role escalation and missing change reason',()=>{
 assert.equal(employeeInput.parse(valid).code,'EMP-01');
 for(const change of [{joinDate:'2026-02-30'},{salary:'1.001'},{salary:'-1'},{role:'owner'},{employeeId:'10000000-0000-4000-8000-000000000003',reason:''}])assert.equal(employeeInput.safeParse({...valid,...change}).success,false);
});
