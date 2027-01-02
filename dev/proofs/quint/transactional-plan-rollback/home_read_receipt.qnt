// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
module home_read_receipt {
  import home_entry_read as H from "./home_entry_read"
  import metal_receipt_custody as M from "../async-metal-pipeline/metal_receipt_custody"
  import pool_issuer_restart as P from "../async-metal-pipeline/pool_issuer_restart"

  // owner and incarnation of the host-readable destination are fixed before submit.
  type Key={entry:H::Key, gen:int, ticket:P::Ticket, row:M::Native, dest:int}
  pure val orig:Key={entry:H::key(9),gen:2,ticket:P::cold,row:M::original,dest:6}
  pure val rebound:Key={...orig,entry:H::key(10),ticket:M::nextTicket,row:M::rebound,dest:7}
  type S={read:H::S, metal:M::Run, dest:Key, visible:bool, slotWord:int,
          archived:int, adopted:int, gone:bool, adoptions:int}
  // -1 denotes unavailable, -2 terminal failure; fixture words are nonnegative.
  pure def issue(credit:bool):S={
    val prep=H::runOps(H::boot(9),["install","consumeA","joinB","post","publish","refill","lease"])
    val reg=M::register(M::blank,orig.ticket,orig.row,credit)
    val m=M::submit(reg)
    {read:if(m.slot.submitted) H::runOps(prep,["admit"]) else prep,metal:m,dest:orig,
     visible:false,slotWord:-1,archived:-1,adopted:-1,gone:false,adoptions:0}
  }
  pure def perform(s:S):S={
    val d=H::runOps(s.read,["deviceRead"])
    if(s.metal.slot.native==orig.row and s.metal.slot.submitted and s.metal.slot.status==0 and
       d.physical>s.read.physical) {...s,read:d,slotWord:d.value} else s
  }
  pure def finish(s:S,status:int):S=
    if(s.metal.slot.native==orig.row and (status==2 or s.read.physical==1))
      {...s,metal:M::gpuExit(s.metal,status)} else s
  pure def seal(s:S,k:Key):S={
    val m=M::capture(s.metal,k.row)
    if(k!=orig or s.gone or s.archived != -1 or not(M::matches(m,k.ticket,k.row))) s
    else {
      val status=m.book.get(M::key(k.ticket)).status
      val word=if(status==2) -2 else
        if(status==1 and s.visible and s.dest==k and s.slotWord>=0) s.slotWord else -1
      {...s,metal:m,archived:word}
    }
  }
  pure def step(s:S,k:Key,op:str):S=
    if(k!=orig) s
    else if(op=="acquire" and s.metal.slot.native==k.row and s.metal.slot.status==1 and s.dest==k)
      {...s,visible:true}
    else if(op=="seal") seal(s,k)
    else if(op=="drain" and s.archived != -1)
      {...s,metal:M::drain(s.metal,(k.row._1,k.row._3))}
    else if(op=="reuse" and s.metal.pinDrops==1 and s.dest==k)
      {...s,metal:M::reuseSlot(s.metal),dest:rebound,slotWord:-1,visible:false}
    else if(op=="write42" and s.metal.slot.native==rebound.row and s.metal.slot.submitted and s.metal.slot.status==0)
      {...s,metal:M::gpuExit(s.metal,1),slotWord:999}
    else if(op=="adopt" and s.archived != -1 and s.adopted == -1)
      {...s,adopted:s.archived,adoptions:s.adoptions+1}
    else if(op=="collect" and s.metal.pinDrops==1 and s.archived != -1 and s.adopted==s.archived)
      {...s,gone:true,archived:-1}
    else if(op=="restart") {...s,metal:M::restart(s.metal)}
    else s

  pure def drive(s:S,ops:List[str]):S=ops.foldl(s,(a,op)=>step(a,orig,op))
  pure val rescue=["acquire","seal","drain","reuse","adopt","collect"]
  pure def safe(s:S,expected:int):bool=all {
    s.read.physical<=1, s.adoptions<=1, s.metal.pinDrops<=1,
    s.archived != -1 implies s.archived==expected,
    s.adopted != -1 implies s.adopted==expected,
    s.metal.pinDrops==1 implies s.archived==expected or s.gone,
    s.gone implies s.adopted==expected and s.metal.pinDrops==1
  }
  run reusedSlotEscrowTest = assert({
    val end=finish(perform(issue(true)),1)
    val cut=drive(end,["restart","seal","drain"])
    val newSlot=drive(cut,["acquire","seal","drain","reuse","write42","restart"])
    val done=drive(newSlot,["adopt","adopt","collect","seal","collect"])
    cut.archived == -1 and cut.metal.pinDrops==0 and newSlot.metal.slot.native==rebound.row and
      newSlot.slotWord==999 and newSlot.archived==223 and newSlot.adopted == -1 and
      done.adopted==223 and done.adoptions==1 and done.read.issues==1 and done.read.physical==1 and
      done.gone and not(done.metal.hint)
  })
  run allHandoffOrdersEscrowTest = assert({
    val ops=["acquire","seal","adopt","drain","reuse","collect"]
    val orders=P::permutations([0,1,2,3,4,5])
    orders.size()==720 and Set(0,1,2).forall(mode=>{
      // Failure can precede the load or follow it. Neither authorizes bytes.
      val s=if(mode==0) finish(issue(true),2) else finish(perform(issue(true)),mode)
      val expected=if(mode==1) 223 else -2
      orders.forall(xs=>{
        val trace=xs.foldl([],(seq,i)=>seq.append(ops[i]))
        val mid=drive(s,trace)
        val done=drive(mid,rescue)
        safe(mid,expected) and safe(done,expected) and done.gone and
          done.adoptions==1 and done.metal.pinDrops==1 and done.adopted==expected and
          done.read.physical==s.read.physical
      })
    })
  })
  run identityAndCreditEscrowTest = assert({
    val blocked=finish(perform(issue(false)),1)
    val ended=drive(finish(perform(issue(true)),1),["acquire"])
    val skew={...ended,dest:{...orig,dest:7}}
    val held=drive(ended,["seal","adopt","collect"])
    val drained=drive(ended,["seal","drain","collect"])
    blocked.read.issues==0 and not(blocked.metal.slot.submitted) and
      seal(skew,orig).archived == -1 and seal(ended,rebound)==ended and
      step(drained,{...orig,entry:H::key(10)},"adopt")==drained and
      step(held,{...orig,row:M::rebound},"drain")==held and
      not(held.gone) and not(drained.gone) and drained.adopted == -1
  })
  run overwrittenDestinationEscrowTest = assert({
    val end=drive(finish(perform(issue(true)),1),["acquire","seal","drain","reuse","write42"])
    // Mutant retains only success and borrows the current slot on reconciliation.
    val status=end.metal.book.get(M::key(orig.ticket)).status
    val wrong=if(status==1) end.slotWord else -1
    status==1 and wrong==999 and wrong!=end.read.value and step(end,orig,"adopt").adopted==223
  })
}
