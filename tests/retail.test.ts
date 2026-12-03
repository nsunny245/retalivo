import test from 'node:test';
import assert from 'node:assert/strict';
import {checkout,initialProducts,safeCsv} from '../lib/retail.ts';
test('checkout conserves quantities and snapshots integer monetary amounts',()=>{const{products,sale}=checkout(initialProducts,{'1':2,'2':1},'Cash','request-1',[]);assert.equal(sale.total,495000);assert.equal(products[0].stock,40);assert.equal(products[1].stock,7);assert.equal(sale.lines[0].cost,110000);assert.equal(initialProducts[0].stock,42)});
test('checkout rejects overselling without changing source stock',()=>{assert.throws(()=>checkout(initialProducts,{'2':9},'Cash','request-1',[]),/Stock changed/);assert.equal(initialProducts[1].stock,8)});
test('checkout rejects fractional, empty and duplicate requests',()=>{assert.throws(()=>checkout(initialProducts,{'1':1.5},'Cash','one',[]));assert.throws(()=>checkout(initialProducts,{},'Cash','one',[]));const{sale}=checkout(initialProducts,{'1':1},'Cash','one',[]);assert.throws(()=>checkout(initialProducts,{'1':1},'Cash','one',[sale]),/already/)});
test('CSV quotes delimiters and neutralizes spreadsheet formulas',()=>{assert.equal(safeCsv([['=1+1','name,"quoted"',12]]),'"\'=1+1","name,""quoted""","12"')});
