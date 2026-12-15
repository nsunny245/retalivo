import {test} from 'node:test';import assert from 'node:assert/strict';
import {percentile,summary} from '../scripts/performance/metrics.mjs';
test('performance percentiles use nearest rank and failed requests cannot pass budget',()=>{
 assert.equal(percentile(Array.from({length:100},(_,i)=>i+1),.95),95);
 assert.equal(percentile([], .95),null);
 assert.equal(summary([{ok:true,ms:499}]).passed,true);
 assert.equal(summary([{ok:true,ms:500}]).passed,false);
 assert.equal(summary([{ok:true,ms:5},{ok:false,ms:1}]).passed,false);
 assert.equal(summary([]).passed,false);
});
