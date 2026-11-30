// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
module queue_evidence {
  import cohort_planning as Plan from "./cohort_planning"
  import cohort_window as C from "./cohort_window"
  import gerbil_actor_wave as G from "./gerbil_actor_wave"
  import structured_batch as B from "./structured_batch"

  type Span = {lo:int, hi:int}
  type Key = {physical:int, position:int, ticket:(int,int,int)}
  type Issue = {key:Key, commit:Span, elapsed:Span}
  type Evidence = {origin:Span, expected:List[Key], issues:List[Issue], boundThroughFallback:bool}
  pure def span(lo:int,hi:int): Span = {lo:lo,hi:hi}
  pure def valid(x:Span): bool = 0<=x.lo and x.lo<=x.hi
  pure def extend(prior:Span,i:Issue): Span =
    span(G::maxTime(prior.lo,i.commit.lo)+i.elapsed.lo,
         G::maxTime(prior.hi,i.commit.hi)+i.elapsed.hi)
  // expected is the physical-queue owner's immutable, contiguous ledger
  // between its qualified origin and B's reservation, independent of the
  // worker report. Context-local ticket epochs need not increase across it.
  pure def bounds(e:Evidence,now:int): List[Span] =
    if (not(e.boundThroughFallback) or not(valid(e.origin)) or
        e.issues.foldl([],(ks,i)=>ks.append(i.key))!=e.expected or not(e.issues.indices().forall(n=>{
          val i=e.issues[n]
          valid(i.commit) and valid(i.elapsed) and i.commit.hi<=now
        }))) [] else [e.issues.foldl(e.origin,extend)]
  // The singleton has its own admission. An absent optional report leaves
  // its booked submit turn intact. pending is deliberately not a time bid.
  pure def decision(e:Evidence,now:int): (int,bool) = {
    val b=bounds(e,now)
    if (b==[]) (3,false) else {
      val cut=Plan::compiled({lo:b[0].lo,hi:b[0].hi,due:47,other:20})
      if (cut<now) (3,false) else (cut,true)
    }
  }
  pure val first:Key={physical:10,position:40,ticket:(12,0,4)}
  pure val second:Key={physical:10,position:41,ticket:(11,0,4)}
  pure val x:Issue={key:first,commit:span(0,0),elapsed:span(4,7)}
  pure val y:Issue={key:second,commit:span(2,2),elapsed:span(4,8)}
  pure val paid:Evidence={origin:span(0,0),expected:[first,second],issues:[x,y],boundThroughFallback:true}
  pure def durations(d1:int,d2:int): int = G::maxTime(d1,2)+d2
  run evidenceOriginTest = {
    val delayed=y.with("commit",span(1,3))
    val gapped=y.with("commit",span(10,12))
    val stale=y.with("key",second.with("ticket",(11,0,3)))
    val foreign=y.with("key",first)
    assert(and {
      bounds(paid,3)==[span(8,15)] and decision(paid,3)==(11,true),
      bounds(paid.with("issues",[x,delayed]),2)==[],
      bounds(paid.with("issues",[x,gapped]),12)==[span(14,20)],
      bounds(paid.with("issues",[x,stale]),3)==[] and bounds(paid.with("issues",[x,foreign]),3)==[],
      bounds(paid.with("issues",[y,x]),3)==[] and bounds(paid.with("issues",[y]),3)==[],
      bounds(paid.with("issues",[x,y.with("elapsed",span(8,4))]),3)==[],
      decision(paid.with("boundThroughFallback",false),3)==(3,false),
      tuples(4.to(7),4.to(8)).forall(w=>durations(w._1,w._2)>=8 and durations(w._1,w._2)<=15),
      durations(4,4)==8 and durations(7,8)==15,
      // Overlap permits the second command to finish at 2+4=6.
      G::maxTime(4,2+4)<8,
    })
  }
  run evidencePolicyTest = {
    val loose=paid.with("issues",[x,y.with("elapsed",span(3,8))])
    val early=durations(4,3)
    val late=durations(7,8)
    // Both originals have been submitted and neither has finished at t=3.
    val safe=decision(loose,3)
    val unsafe=decision(paid,3)
    val eager=C::execute(late,10,3,true,25,55)
    val grouped=C::execute(late,10,unsafe._1,unsafe._2,25,55)
    val ungrouped=C::execute(late,-1,unsafe._1,unsafe._2,25,55)
    val refused=C::execute(early,10,safe._1,safe._2,25,55)
    val mistaken=C::execute(early,10,unsafe._1,unsafe._2,25,55)
    val earlyPeer=C::execute(late,2,3,true,25,55)
    val both=C::execute(late,2,unsafe._1,unsafe._2,25,55)
    assert(and {
      early==7 and late==15 and bounds(loose,3)==[span(7,15)] and safe==(3,false),
      refused.sealed==31 and mistaken.sealed==47,
      eager.sealed==47 and grouped.sealed==47 and ungrouped.sealed==47,
      eager.receipts.length()==2 and grouped.receipts.length()==1 and ungrouped.receipts.length()==1,
      earlyPeer.receipts.length()==1 and both.receipts.length()==1 and earlyPeer.sealed==both.sealed,
      grouped.deviceFree==20 and eager.deviceFree==32 and ungrouped.deviceFree==19,
      eager.env.batch.rows.get(B::a).result==grouped.env.batch.rows.get(B::a).result and
        eager.env.batch.rows.get(B::b).lastWrite==grouped.env.batch.rows.get(B::b).lastWrite and
        grouped.env.batch.rows.get(B::b).sent==2 and grouped.env.consumed==1 and B::safe(grouped.env.batch),
    })
  }
}
