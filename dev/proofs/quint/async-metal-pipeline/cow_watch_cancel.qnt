// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
module cow_watch_cancel {
  import cow_watch_admission as A from "./cow_watch_admission"
  import cow_timer_watch as W from "./cow_timer_watch"
  import cow_wake_help as H from "./cow_wake_help"
  import cow_join_park as P from "./cow_join_park"

  pure val older=A::request(2,6)
  pure val posted=A::post(A::post(A::full,2,older),2,A::cold)
  pure val two=A::paid(A::paid(posted,0),1)
  pure val oldReceipt=A::due(A::pressure(two,2),0)
  pure val third=A::probe(A::retire(oldReceipt.s,oldReceipt.w,oldReceipt.receipt))
  pure val oldPick=A::sample(third).head()
  pure def revoke(s:A::State):A::State=A::cancel(s,older.offer.key,oldPick.entry)
  pure val revoked=revoke(third)
  pure val skipped=A::skipCancelled(revoked,oldPick)
  pure val newPick=A::sample(skipped).head()
  pure val bound=A::materialize(A::claim(skipped,newPick),newPick)

  run cancelThirdReturnTest = {
    val watched=bound.bank.seats.get(oldPick.index).w
    val home=W::park(bound.bank,A::preparing(A::cold),watched.index)
    val proof=home.with("w",P::inspect(P::commit17(home.w)))
    val active=W::probe(bound.bank,proof,watched.index,16)
    val ran=W::finish(active,proof,watched)
    assert(third.returns==3 and oldPick.entry.ordinal==0 and oldPick.index==0 and
      third.fence==2 and not(A::eligibleToPark(third,older)) and A::skipCancelled(third,oldPick)==third and
      A::claim(revoked,oldPick)==revoked and revoked.cancelled.contains(oldPick.entry) and
      A::cancel(third,A::cold.offer.key,oldPick.entry)==third and
      A::cancel(third,older.offer.key,oldPick.entry.with("ordinal",1))==third and
      skipped.returns==third.returns and skipped.bank==third.bank and newPick.entry.ordinal==1 and
      newPick.entry.intent==A::cold and newPick.turn==oldPick.turn and newPick.tag==oldPick.tag and
      newPick.index==oldPick.index and bound.grants.length()==3 and bound.returns==3 and
      not(bound.awarded.keys().contains(oldPick.entry)) and A::eligibleToPark(bound,A::cold) and
      ran.links==[H::original] and ran.takes==ran.links and H::safe(ran))
  }

  run cancelLateMessagesTest = {
    val reserved=A::claim(skipped,newPick)
    val cuts=[skipped,reserved,bound]
    // Replay the old sampled operations, original release and cancellation on
    // each side of the new claim/materialization boundary, in every order.
    val events=Set(0,1,2,3,4,5)
    val ok=cuts.indices().forall(i=>events.forall(e=>{
      val s=cuts.nth(i)
      val replay=if (e==0) A::claim(s,oldPick) else if (e==1) A::materialize(s,oldPick)
        else if (e==2) A::skipCancelled(s,oldPick) else if (e==3) revoke(s)
        else if (e==4) A::post(s,2,older) else A::retire(s,oldReceipt.w,oldReceipt.receipt)
      replay==s
    }))
    // The two samples share the physical index, return number and proposed
    // tag. A seat-only publication can fabricate a lease for the cancelled head.
    val mutant=W::bind(skipped.bank,A::preparing(older),oldPick.index,older.due)
    assert(ok and oldPick!=newPick and mutant.seats.get(oldPick.index).w.offer==older.offer and
      mutant.seats.get(oldPick.index).w.tag==newPick.tag and
      A::materialize(skipped,oldPick)==skipped and A::materialize(bound,newPick)==bound)
  }

  run cancelBindWinsTest = {
    val won=A::claim(third,oldPick)
    val late=revoke(won)
    val installed=A::materialize(late,oldPick)
    // Keep the closing lease in seat 0 throughout. Qualified returns on
    // seat 1 alone suffice to exercise the worst-case cold admission bound.
    val five=range(3,5).foldl(installed,(v,i)=>A::assignVacancy(A::freeOne(A::pressure(v,i),1)))
    val six=A::assignVacancy(A::freeOne(A::pressure(five,5),1))
    assert(not(late.cancelled.contains(oldPick.entry)) and late.closing==Set(oldPick) and
      late.awarded.get(oldPick.entry)==oldPick and late.bank==third.bank and
      A::skipCancelled(late,oldPick)==late and A::materialize(late,newPick)==late and
      not(A::eligibleToPark(installed,older)) and installed.grants.length()==3 and
      installed.bank.seats.get(0).w.offer==older.offer and not(A::eligibleToPark(five,A::cold)) and
      six.returns==6 and A::eligibleToPark(six,A::cold) and six.bank.seats.get(0)==installed.bank.seats.get(0))
  }

  run cancelEveryRaceCutTest = {
    // Two competing writers, shard claim before its finish. Interleave a
    // cancellation at all three cuts and vary the competing traffic on
    // all three subsequent returns. A delayed cancel notification is omitted.
    assert(0.to(2).forall(cut=>0.to(2).powerset().forall(hot=>{
      val a=if (cut==0) revoke(third) else third
      val b=A::claim(a,oldPick)
      val c=if (cut==1) revoke(b) else b
      val d=A::materialize(c,oldPick)
      val e=if (cut==2) revoke(d) else d
      val installed=if (cut==0) A::assignVacancy(e) else e
      val last=range(0,3).foldl(installed,(v,i)=>{
        if (A::eligibleToPark(v,A::cold)) v else {
          val arrivals=if (hot.contains(i)) A::pressure(v,3+i) else v
          A::assignVacancy(A::freeOne(arrivals,1))
        }
      })
      A::eligibleToPark(last,A::cold) and last.returns<=6 and
        last.grants.select(w=>w.offer==A::cold.offer).length()==1 and
        (if (cut==0) installed.returns==3 and A::eligibleToPark(installed,A::cold)
         else not(A::eligibleToPark(installed,A::cold)) and installed.closing==Set(oldPick))
    })))
  }

  run cancelTailFenceTest = {
    val first=A::post(A::full,0,A::request(0,10))
    val queued=A::post(first,2,A::cold)
    val visit=A::probe(A::freeOne(queued,0))
    val p=A::sample(visit).head()
    val extra=A::post(visit,0,A::request(0,11))
    val x=A::skipCancelled(A::cancel(extra,p.entry.intent.offer.key,p.entry),p)
    val cold=A::assignVacancy(x)
    assert(visit.fence==1 and x.selected == -1 and x.pos==1 and x.vacancy==0 and
      A::pending(x,0)==[A::request(0,11)] and cold.returns==1 and A::eligibleToPark(cold,A::cold))
  }
}
