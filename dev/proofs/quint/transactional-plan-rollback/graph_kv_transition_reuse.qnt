// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
module graph_kv_transition_reuse {
  type Op = {scale:int,bias:int}
  pure def applyOp(a:Op,x:int):int = a.scale*x+a.bias
  pure def combine(a:Op,b:Op):Op = {scale:b.scale*a.scale,bias:b.scale*a.bias+b.bias}
  pure val ops = Set({scale:0,bias:3},{scale:1,bias:1},{scale:2,bias:-1},{scale:-1,bias:1})
  pure val identity = {scale:1,bias:0}
  pure def summary(xs:List[Op]):Op = xs.foldl(identity,(s,a)=>combine(s,a))
  pure def baseline(xs:List[Op],x:int):int = xs.foldl(x,(s,a)=>applyOp(a,s))
  type Request = {operands:int, demandIntermediate:bool, fullState:bool, exactProvider:bool}
  pure val exactTerminal = {operands:9,demandIntermediate:false,fullState:true,exactProvider:true}
  pure def admit(r:Request):bool =
    r.operands==9 and not(r.demandIntermediate) and r.fullState and r.exactProvider
  run freshInputTest = assert(ops.forall(a=>ops.forall(b=>ops.forall(c=>
    (-3).to(3).forall(x=>applyOp(summary([a,b,c]),x)==baseline([a,b,c],x))))))
  run wrongEndpointTest = assert({
    val xs=[{scale:2,bias:1},{scale:3,bias:-4}]
    baseline(xs,2)==11 and applyOp(summary(xs),5)==29 and
    summary(xs)!=summary([xs.nth(1),xs.nth(0)])
  })
  run hiddenObservationTest = assert({
    val a=[{scale:1,bias:2},{scale:1,bias:-2}]
    val b=[{scale:1,bias:3},{scale:1,bias:-3}]
    summary(a)==summary(b) and applyOp(a.nth(0),0)!=applyOp(b.nth(0),0) and
    not(admit({...exactTerminal,demandIntermediate:true}))
  })
  run providerCutTest = assert(admit(exactTerminal) and
    not(admit({...exactTerminal,exactProvider:false})) and
    not(admit({...exactTerminal,fullState:false})) and
    not(admit({...exactTerminal,operands:10})))
}
