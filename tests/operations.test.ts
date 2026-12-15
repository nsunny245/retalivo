import {test} from 'node:test';import assert from 'node:assert/strict';
import {faultScope,healthResult} from '../lib/operations.ts';
test('operations health and fault tags never expose arbitrary source values',()=>{
 assert.equal(faultScope('/customers?email=private@example.invalid'),'unknown');
 assert.equal(faultScope('database'),'database');
 assert.deepEqual(healthResult(true,'abcdef1234567890'),{status:'ok',revision:'abcdef123456'});
 assert.deepEqual(healthResult('true','secret-value'),{status:'degraded',revision:'local'});
});
