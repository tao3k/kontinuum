// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
module cow_timer_inbox {
  import cow_wake_help as H from "./cow_wake_help"
  import cow_join_park as P from "./cow_join_park"
  import cow_seal_discovery as D from "./cow_seal_discovery"
  import descendant_cow_join as N from "./descendant_cow_join"
  import sealed_cow_outbox as O from "./sealed_cow_outbox"

  type Alarm = { offer: H::Offer, due: int }
  type Mode = Check | Enter | Sleep | Pull | Stopped
  // saved is the receiver's private absolute cutoff. advertised is the
  // shared wake-dl. -1 means infinity, -2 means no nudge requested.
  type Wheel = { mode: Mode, saved: int, advertised: int, held: bool,
                 mail: bool, inbox: List[Alarm], heap: List[Alarm] }
  pure val base: Wheel = {mode: Check, saved: -1, advertised: -2, held: false,
                          mail: false, inbox: [], heap: []}
  pure val wanted: Alarm = {offer: H::token, due: 10}
  pure def earlier(d: int, limit: int): bool = limit == -1 or (limit >= 0 and d < limit)
  pure def cutoff(w: Wheel, span: int, now: int): int =
    w.heap.foldl(if (span < 0) -1 else now + span, (m,a) => if (earlier(a.due,m)) a.due else m)
  pure def appendHeld(w: Wheel, a: Alarm): Wheel =
    {...w, inbox: [a].concat(w.inbox), held: true,
     advertised: if (earlier(a.due,w.advertised)) -2 else w.advertised}
  pure def release(w: Wheel): Wheel = w.with("held",false)
  pure def send(w: Wheel, owed: bool): Wheel = if (owed) w.with("mail",true) else w
  pure def shard(w: Wheel, span: int, now: int): Wheel = match w.mode {
    | Check => if (w.held) w else if (w.inbox != [])
               {...w, mail: false, mode: Pull}
               else { val d = cutoff(w,span,now)
                      {...w, mail: false, mode: Enter, saved: d, advertised: d} }
    | Enter => if (w.mail or (w.saved >= 0 and w.saved <= now))
               {...w, mode: Pull, mail: false} else w.with("mode",Sleep)
    | Sleep => if (w.mail or (w.saved >= 0 and w.saved <= now))
               {...w, mode: Pull, mail: false} else w
    | Pull => if (w.held) w else
              {...w, mode: Check, heap: w.inbox.concat(w.heap), inbox: [], advertised: -2}
    | Stopped => w
  }
  pure def turns(w: Wheel, span: int, now: int, n: int): Wheel =
    range(0,n).foldl(w,(v,_) => shard(v,span,now))
  pure def asleep(span: int): Wheel = turns(base,span,0,2)
  pure def paused(w: Wheel,a: Alarm): Wheel = release(appendHeld(w,a))

  // Only a detached, live and due payload can fire. Removal from this heap
  // and transfer to the running callback reflect Gambit's one-shot fire.
  type Batch = { wheel: Wheel, home: H::S }
  pure def fire(b: Batch, a: Alarm, now: int): Batch = {
    if (not(b.wheel.heap.indices().exists(i => b.wheel.heap.nth(i)==a)) or a.due > now) b
    else {
      val s = b.home
      val registered = if (H::eligible(s,a.offer) and not(s.deadline.keys().contains(a.offer)))
        {...s, live: s.live.union(Set(a.offer)), deadline: s.deadline.put(a.offer,a.due)} else s
      {wheel: b.wheel.with("heap",b.wheel.heap.select(other => other != a)),
       home: H::fire(registered,a.offer,now)}
    }
  }
  pure def repair(b: Batch, a: Alarm): Batch =
    b.with("home",range(0,4).foldl(b.home,(s,_) => H::assist(s,a.offer)))
  pure def cycle(b: Batch, now: int): Batch = {
    val a: Alarm = {offer:H::binding(b.home.w.key),due:now+10}
    val sleeping = turns(b.wheel,16,now,2)
    val discovered = turns(paused(sleeping,a),16,now+16,2)
    val assisted = repair(fire({wheel:discovered,home:b.home},a,now+16),a)
    assisted.with("home",H::take(assisted.home))
  }
  pure def descendants(first: Batch, pay: bool): Batch = {
    val p = first.home.with("w",P::wait(first.home.w))
    val child = cycle(first.with("home",p.with("w",p.w.with("w",D::record(p.w.w,N::grand)))),16)
    val late = child.home.with("w",P::wait(child.home.w))
    if (pay) cycle(child.with("home",late.with("w",late.w.with("w",D::receipt(late.w.w)))),32)
    else child.with("home",late)
  }

  // Interleave the two publisher steps with four daemon steps, stopping 17
  // immediately after unlock. Exercise each possible position of its late
  // nudge too, including a nudge flushed before the last locked check.
  run inboxEveryCutTest = {
    val shuffles = 0.to(5).powerset().filter(xs => xs.size()==2)
    assert(shuffles.size()==15 and shuffles.forall(pub => 0.to(6).forall(at => {
      val e = range(0,6).foldl({w:base,pc:0,owed:false},(v,i) => {
        val w = if (i == at and v.pc==2) send(v.w,v.owed) else v.w
        if (not(pub.contains(i))) v.with("w",shard(w,16,0))
        else if (v.pc==0) {w:appendHeld(w,wanted),pc:1,owed:earlier(10,w.advertised)}
        else {w:release(w),pc:2,owed:v.owed}
      })
      val seen = turns(e.w,16,16,2)
      seen.inbox==[] and seen.heap==[wanted] and not(e.w.held)
    })))
  }

  run inboxNativeCutsTest = {
    val parked = asleep(-1)
    val stuck = paused(parked,wanted)
    val hot = {offer: H::token.with("node",2000),due:9}
    val another = paused(stuck,hot)
    val locked = appendHeld(asleep(16),wanted)
    val timed = shard(locked,16,16)
    val prior = turns(base.with("heap",[hot]),-1,0,2)
    val oldTimeout = turns(paused(prior,wanted),-1,9,2)
    val awakened = turns(send(stuck,true),-1,0,2)
    val future = fire({wheel:oldTimeout,home:H::published},wanted,9)
    assert(earlier(10,parked.advertised) and stuck.advertised == -2 and stuck.saved == -1 and
      shard(stuck,-1,100)==stuck and not(earlier(hot.due,stuck.advertised)) and
      shard(another,-1,100)==another and timed.mode==Pull and shard(timed,16,100)==timed and
      turns(stuck.with("mode",Stopped),16,100,2).heap==[] and
      awakened.heap==[wanted] and oldTimeout.heap.indices().exists(i => oldTimeout.heap.nth(i)==wanted) and
      not(H::protected(future.home,wanted.offer)) and future.wheel.heap.indices().exists(i => future.wheel.heap.nth(i)==wanted) and
      turns(paused(base,wanted),-1,0,2).heap==[wanted])
  }

  run inboxSenderRaceTest = {
    val w = asleep(16)
    val initial: Batch = {wheel:paused(w,wanted),home:H::published}
    // Five resumed-publisher steps race the daemon's two receive steps,
    // one due fire and four callback inspections. Try the old link again
    // after dequeue. The timer is eligible before either participant runs.
    val orders = 0.to(11).powerset().filter(xs => xs.size()==5)
    assert(orders.size()==792 and orders.forall(pub => {
      val endState = range(0,12).foldl({b:initial,p:0,d:0},(v,i) => {
        val b = v.b
        if (pub.contains(i)) {
          val updated = if (v.p==0)
            {wheel:send(b.wheel,earlier(wanted.due,w.advertised)),home:H::prepare(b.home,wanted.offer)}
            else if (v.p==1) b.with("home",H::reserve(b.home,wanted.offer))
            else if (v.p==2) b.with("home",H::link(b.home,H::original))
            else if (v.p==3) b.with("home",H::nudge(b.home,H::original))
            else b.with("home",H::ack(b.home,H::original))
          {...v,b:updated,p:v.p+1}
        } else {
          val updated = if (v.d<2) b.with("wheel",shard(b.wheel,16,16))
            else if (v.d==2) fire(b,wanted,16)
            else b.with("home",H::assist(b.home,wanted.offer))
          {...v,b:updated,d:v.d+1}
        }
      }).b
      val taken = H::take(endState.home)
      endState.wheel.inbox==[] and endState.wheel.heap==[] and H::safe(taken) and
        taken.links==[H::original] and taken.takes==taken.links and taken.credit==0 and
        taken.w.acks.contains(H::token.key) and H::link(taken,H::original)==taken
    }))
  }

  run inboxSubmitAndReplayTest = {
    val w = asleep(16)
    val cut = paused(w,wanted)
    val seen = turns(cut,16,16,2)
    val firing = fire({wheel:seen,home:H::published},wanted,16)
    val help = repair(firing,wanted)
    val first = H::take(help.home)
    val unpaid = descendants(help.with("home",first),false).home
    val done = descendants(help.with("home",first),true)
    val submitted = done.home
    val delayed = send(turns(done.wheel,16,48,2),earlier(10,w.advertised))
    val replay = fire({wheel:turns(delayed,16,49,2),home:submitted},wanted,49)
    val left = H::leave(H::ack(H::nudge(H::link(H::reserve(replay.home,H::token),H::original),H::original),H::original))
    assert(w.mode==Sleep and earlier(10,w.advertised) and cut.advertised == -2 and cut.saved==16 and
      turns(cut,16,15,2)==cut and fire({wheel:cut,home:H::published},wanted,32).home==H::published and
      first.takes==[H::original] and unpaid.w.w.core.tree.batch.cmd==[] and
      not(P::exited(submitted.w)) and submitted.links==submitted.takes and submitted.links.length()==3 and
      submitted.w.w.core.tree.batch.cmd.length()==1 and O::validSubmit(submitted.w.w.core) and
      replay.home==submitted and left.takes==submitted.takes and left.links==submitted.links and
      left.w.w.core.tree.batch.cmd==submitted.w.w.core.tree.batch.cmd and P::exited(left.w) and H::safe(left))
  }
}
