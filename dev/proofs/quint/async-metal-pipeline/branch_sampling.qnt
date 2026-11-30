// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
module branch_sampling {
  import structured_batch as B from "./structured_batch"
  import structured_row as R from "./structured_row"
  import head_routes as H from "./head_routes"
  import token_piece_wave as T from "./token_piece_wave"
  import structured_writer as W from "./structured_writer"

  type Account = { policy: int, stream: int, live: int, sealed: int }
  type Bound = { orig: R::Origin, policy: int, stream: int, start: int, mask: R::Mask, fixedMass: List[int] }
  type Parts = List[List[(int,int)]]
  type RowReturn = MassImage(Parts) | StateUpdated(R::Origin) | Failed
  type Flight = { ticket: (int,int,int), rows: List[Bound], images: List[RowReturn], signaled: bool }
  type Job = { bound: Bound, parts: Parts, sums: List[int], massTotal: int, limit: int, cursor: int }
  type Proposal = { bound: Bound, finish: int, token: int }
  type S = { batch: B::S, accounts: int -> Account, flight: List[Flight], jobs: int -> List[Job],
             borrowed: int -> List[Job], proposals: int -> List[Proposal], hiddenReaders: Set[int] }
  pure def withPolicy(aStream: int,usePeakTable: bool): S = {
    val base = B::prefilled
    val policy = if (usePeakTable) 18 else 17
    val kind = if (usePeakTable) H::GatheredMass({policy:policy,maxMass:4,accumulator:16,zeroGapMass:4,stateOnly:true}) else H::IntegerMass(policy)
    val catalog = base.catalog.with("entries",base.catalog.entries.foldl([], (es,e) =>
      es.append({ ...e,kind:kind,cap:4,binary:e.binary+(if (usePeakTable) 40 else 20) })))
    {batch:base.with("catalog",catalog),accounts:Map(B::a->{policy:policy,stream:aStream,live:0,sealed:0},
      B::b->{policy:policy,stream:22,live:0,sealed:0}),flight:[],jobs:B::both.mapBy(_=>[]),
      borrowed:B::both.mapBy(_=>[]),proposals:B::both.mapBy(_=>[]),hiddenReaders:Set()}
  }
  pure def init(aStream: int): S = withPolicy(aStream,false)
  pure val ids = [0,1,2,3,4,5,66,67,193]
  pure def mass(t: int): int =
    if (Set(1,3,193).contains(t)) 2 else if (Set(4,67).contains(t)) 3 else 1
  pure def image(m: R::Mask): Parts =
    range(0,R::shards(m.key.row).size()).foldl([], (parts,shard) =>
      parts.append(ids.select(t => m.allowed.contains(t) and t/R::tokenWidth(m.key)==shard)
        .foldl([], (bins,t)=>bins.append((t,mass(t))))))
  // An observable row peak changes after the mask changes. ID 255 is a
  // deliberately high unmapped score and must be excluded before the peak.
  pure def scoreLevel(row: int,t: int): int = {
    val base = if (t==255) 20 else if (t==193 or t==2) 3 else if (t==0 or t==4) 2 else if (t==66) 1 else 0
    base + (if (row==B::b) 4 else 0)
  }
  pure def peak(parts: List[int]): int = parts.foldl(0,(a,b)=>if (a>b) a else b)
  pure def atPeak(row: int,t: int,center: int): int = {
    val d = center-scoreLevel(row,t)
    if (d<0 or d>2) 0 else [4,2,1][d]
  }
  pure def scoreShards(m: R::Mask): List[List[int]] =
    range(0,R::shards(m.key.row).size()).foldl([], (xs,i) =>
      xs.append(ids.select(t=>m.allowed.contains(t) and t/R::tokenWidth(m.key)==i)))
  pure def tableImage(m: R::Mask): Parts = {
    val parts = scoreShards(m)
    val highest = peak(parts.foldl([], (xs,ts)=>xs.append(peak(ts.foldl([], (ys,t)=>ys.append(scoreLevel(m.key.row,t)))))))
    parts.foldl([], (xs,ts)=>xs.append(ts.foldl([], (bins,t)=>bins.append((t,atPeak(m.key.row,t,highest))))))
  }
  pure def denseTableTickets(m: R::Mask): List[int] = {
    val projected = range(0,m.key.ctx.domain.rows).foldl([], (xs,t)=>xs.append((t,scoreLevel(m.key.row,t))))
    val valid = projected.select(x=>m.allowed.contains(x._1))
    val highest = peak(valid.foldl([], (xs,x)=>xs.append(x._2)))
    valid.foldl([], (tickets,x)=>{
      val gap = highest-x._2
      val count = if (gap==0) 4 else if (gap==1) 2 else if (gap==2) 1 else 0
      range(0,count).foldl(tickets,(xs,_)=>xs.append(x._1))
    })
  }
  pure def weight(xs: List[(int,int)]): int = xs.foldl(0,(acc,x)=>acc+x._2)
  pure def summaries(parts: Parts): List[int] = parts.foldl([], (acc,xs)=>acc.append(weight(xs)))
  pure def selectBin(xs: List[(int,int)],u: int): int =
    xs.foldl((u,-1), (acc,x) =>
      if (acc._2>=0) acc else if (acc._1<x._2) (0,x._1) else (acc._1-x._2,-1))._2
  pure def sharded(j: Job,u: int): int =
    range(0,j.sums.length()).foldl((u,-1),(acc,i) => if (acc._2>=0) acc else if (acc._1<j.sums[i])
      (0,selectBin(j.parts[i],acc._1)) else (acc._1-j.sums[i],-1))._2
  // Independent serial oracle scans unpartitioned canonical IDs. An
  // accepted word has the same number of representatives per mass unit.
  pure def reference(m: R::Mask,u: int): int = {
    val tickets = ids.select(t => m.allowed.contains(t)).foldl([], (xs,t) =>
      range(0,mass(t)).foldl(xs,(tickets,_)=>tickets.append(t)))
    tickets[u]
  }
  pure def word(stream: int,index: int): int =
    if (stream==99) 7 else if (stream==11) [7,0,4,2][index%4] else [5,0,7,3,2][index%5]
  pure def same(s: S,row: Bound): bool = {
    val id = row.orig.key.row
    val r = s.batch.rows.get(id)
    val a = s.accounts.get(id)
    R::samePlan(r.ctx,s.batch.activePlan) and B::binding(r,id)==row.orig.key and
      a.policy==row.policy and a.stream==row.stream and a.live==row.start
  }
  pure def workers(s: S): int =
    B::workers(s.batch)+B::both.fold(0,(n,id)=>n+s.borrowed.get(id).length())
  // One bounded private image/work cell per branch. A slot can be reused
  // while its retired row waits for further private random words.
  pure def issue(s: S,pack: List[int],slot: int): S = {
    val members = pack.indices().map(i => pack[i])
    if (pack==[] or not(members.subseteq(B::both)) or not(members.forall(id => s.jobs.get(id)==[] and s.proposals.get(id)==[]
        and s.borrowed.get(id)==[] and s.accounts.get(id).policy==s.accounts.get(pack[0]).policy))) s else {
      val needed = members.fold(0,(n,id)=>n+(if (s.batch.rows.get(id).phase==B::NeedMask) R::shards(id).size() else 0))
      if (workers(s)+needed>7) s else {
        val prepared = T::prepare(s.batch,members)
        val batch = B::issueForAt(prepared,pack,false,slot,[s.accounts.get(pack[0]).policy])
        if (batch==prepared) s else {
          val c = batch.fifo[batch.fifo.length()-1]
          val rows = range(0,c.packed.length()).foldl([], (xs,i) => {
            val m = c.packed[i]
            val a = s.accounts.get(m.key.row)
            val fixed = match c.entry.head().kind {
              GatheredMass(q) => if (q.stateOnly and not(s.hiddenReaders.contains(m.key.row)) and
                  m.allowed.size()==1 and q.zeroGapMass>0 and q.zeroGapMass<=8) [q.zeroGapMass] else [] |
              _ => []
            }
            xs.append({orig:R::sourceAt(B::commandKey(c),i,m.key),policy:a.policy,stream:a.stream,start:a.live,mask:m,fixedMass:fixed})
          })
          val cmd = {ticket:B::commandKey(c),rows:rows,images:[],signaled:false}
          { ...s,batch:batch,flight:s.flight.append(cmd) }
        }
      }
    }
  }
  pure def notice(s: S,t: (int,int,int),images: List[RowReturn]): S =
    s.with("flight",s.flight.foldl([], (xs,c)=>xs.append(if (c.ticket==t and not(c.signaled))
      { ...c,images:images,signaled:true } else c)))
  pure def signal(s: S,t: (int,int,int)): S = {
    val cmds = s.flight.select(c=>c.ticket==t)
    if (cmds.length()!=1) s else notice(s,t,cmds.head().rows.foldl([], (xs,r)=>
      xs.append(if (r.fixedMass!=[]) StateUpdated(r.orig)
        else MassImage(if (r.policy==18) tableImage(r.mask) else image(r.mask)))))
  }
  pure def retire(s: S): S = if (s.flight==[] or s.batch.fifo==[]) s else {
    val c = s.flight.head()
    val batch = s.batch.fifo.head()
    if (not(c.signaled) or c.ticket!=B::commandKey(batch)) s else {
      val retired = { ...s,flight:s.flight.tail(),batch:s.batch.with("fifo",s.batch.fifo.tail()) }
      range(0,c.rows.length()).foldl(retired,(u,i)=>{
        val row = c.rows[i]
        val id = row.orig.key.row
        val r = u.batch.rows.get(id)
        if (not(same(u,row)) or r.phase!=B::Decoding) u else {
          val returned = if (c.images.length()==c.rows.length()) c.images[i] else Failed
          val parts = match returned {
            MassImage(data) => if (row.fixedMass==[]) data else [] |
            StateUpdated(origin) => if (origin!=row.orig or row.fixedMass.length()!=1) [] else
              scoreShards(row.mask).foldl([], (xs,ts)=>xs.append(ts.foldl([], (bins,t)=>bins.append((t,row.fixedMass.head()))))) |
            Failed => []
          }
          val sums = summaries(parts)
          val m = sums.foldl(0,(sum,x)=>sum+x)
          val layout = parts.length()==R::shards(id).size() and parts.indices().forall(shard => {
            val bins = parts[shard]
            bins.foldl([], (xs,x)=>xs.append(x._1))==ids.select(t=>row.mask.allowed.contains(t) and
              t/R::tokenWidth(row.orig.key)==shard) and bins.indices().forall(n=>bins[n]._2>=0)
          })
          if (not(layout) or m<=0 or m>8) { ...u,batch:B::updateRow(u.batch,id,B::stopCut(r)),
            accounts:u.accounts.set(id,u.accounts.get(id).with("live",u.accounts.get(id).sealed)) }
          else { ...u,batch:B::updateRow(u.batch,id,r.with("phase",B::Drawing)),
            jobs:u.jobs.set(id,[{bound:row,parts:parts,sums:sums,massTotal:m,limit:8/m*m,cursor:row.start}]) }
        }
      })
    }
  }
  pure def round(s: S,pack: List[int]): S = {
    val issued = issue(s,pack,0)
    retire(signal(issued,issued.flight.head().ticket))
  }
  // One bounded worker turn. A duplicate worker reply also has to match
  // the *scratch* cursor, even when the same logical token is still pending.
  pure def claim(s: S,id: int): S =
    if (workers(s)>=7 or s.borrowed.get(id)!=[] or s.jobs.get(id)==[] or
        not(same(s,s.jobs.get(id).head().bound))) s
    else s.with("borrowed",s.borrowed.set(id,s.jobs.get(id)))
  pure def draw(s: S,id: int,orig: R::Origin,expectedCursor: int): S = if (s.borrowed.get(id)==[]) s else {
    val r = s.batch.rows.get(id)
    val j = s.borrowed.get(id).head()
    if (orig!=j.bound.orig or expectedCursor!=j.cursor) s else {
      val freed = s.with("borrowed",s.borrowed.set(id,[]))
      if (s.jobs.get(id)==[] or not(same(s,j.bound)) or r.phase!=B::Drawing) freed else {
        val w = word(j.bound.stream,j.cursor)
        if (w>=j.limit) freed.with("jobs",s.jobs.set(id,[j.with("cursor",j.cursor+1)])) else {
          val t = sharded(j,w%j.massTotal)
          val p = {bound:j.bound,finish:j.cursor+1,token:t}
          { ...freed,jobs:s.jobs.set(id,[]),proposals:s.proposals.set(id,[p]),
            batch:B::updateRow(s.batch,id,B::candidate(r,j.bound.orig,t)) }
        }
      }
    }
  }
  pure def workerReturn(s: S,id: int): S = if (s.borrowed.get(id)==[]) s else {
    val j = s.borrowed.get(id).head()
    draw(s,id,j.bound.orig,j.cursor)
  }
  pure def turn(s: S,id: int): S = workerReturn(claim(s,id),id)
  pure def decide(s: S,id: int,p: Proposal,pass: bool): S = {
    val r = s.batch.rows.get(id)
    if (workers(s)>=7 or s.proposals.get(id)!=[p] or not(same(s,p.bound)) or r.origin!=[p.bound.orig] or
        r.phase!=B::Review or r.result.head().value!=p.token) s else {
      val review = if (pass) T::review(s.batch,id) else B::deliverReview(B::startCheck(s.batch,id),
        id,r.origin,p.token,[],[],false)
      val verdict = review.rows.get(id)
      val accepted = verdict.reviewed!=[]
      val batch = if (accepted) B::accept(review,id) else B::reject(review,id)
      val updated = batch.rows.get(id)
      val a = s.accounts.get(id)
      if (updated.phase!=B::NeedMask) s else {
        val acc = if (accepted) { ...a,live:p.finish,sealed:if (updated.committed>r.committed) p.finish else a.sealed }
          else a.with("live",a.sealed)
        { ...s,batch:batch,proposals:s.proposals.set(id,[]),accounts:s.accounts.set(id,acc) }
      }
    }
  }
  pure def accept(s: S,id: int): S = decide(s,id,s.proposals.get(id).head(),true)
  pure def service(s: S,id: int): S = accept(turn(turn(s,id),id),id)
  pure def finishPair(s: S): S = service(service(s,B::b),B::a)
  pure def cancel(s: S,id: int): S = {
    val r = s.batch.rows.get(id)
    val a = s.accounts.get(id)
    { ...s,jobs:s.jobs.set(id,[]),proposals:s.proposals.set(id,[]),accounts:s.accounts.set(id,a.with("live",a.sealed)),
      batch:B::updateRow(s.batch,id,B::stopCut(r).with("attempt",r.attempt+1)) }
  }

  run sampledPackTest = {
    val s = init(11)
    val ab = round(s,[B::a,B::b])
    val ba = round(s,[B::b,B::a])
    val split = issue(issue(s,[B::a],0),[B::b],1)
    val early = signal(split,split.flight[1].ticket)
    val unblocked = retire(retire(signal(early,split.flight[0].ticket)))
    val prepared = T::prepare(s.batch,B::both)
    assert(and {
      B::issuePacked(prepared,[B::a,B::b],false)==prepared,
      B::issueForAt(T::ready,[B::a,B::b],false,0,[17])==T::ready,
      B::issueForAt(prepared,[B::a,B::b],false,0,[18])==prepared,
      retire(early)==early,ab.batch.fifo==[],ab.accounts==s.accounts,
      Set(ab,ba,unblocked).forall(u=>{
        val first = finishPair(u)
        val second = finishPair(round(first,[B::b,B::a]))
        and { first.batch.rows.get(B::a).staging.head().value==0,first.batch.rows.get(B::b).staging.head().value==193,
          first.accounts.get(B::a).live==2,first.accounts.get(B::a).sealed==0,
          second.accounts.get(B::a)=={policy:17,stream:11,live:3,sealed:3},second.accounts.get(B::b)=={policy:17,stream:22,live:2,sealed:2},
          second.batch.rows.get(B::a).outbox.foldl([], (xs,x)=>xs.append(x.value))==[0,4],
          second.batch.rows.get(B::b).outbox.foldl([], (xs,x)=>xs.append(x.value))==[193,2],
          B::both.forall(id => {
            val j = u.jobs.get(id).head()
            0.to(j.massTotal-1).forall(i=>sharded(j,i)==reference(j.bound.mask,i))
          })
        }
      })
    })
  }
  run sampledRestoreTest = {
    val pair = round(init(11),[B::b,B::a])
    val firstTry = pair.jobs.get(B::a).head()
    val paused = turn(pair,B::a)
    val firstProposal = turn(paused,B::a).proposals.get(B::a).head()
    val old = turn(paused,B::a)
    val drift = old.with("accounts",old.accounts.set(B::a,old.accounts.get(B::a).with("policy",18)))
    val claimed = claim(paused,B::a)
    val first = service(paused,B::a)
    val second = turn(round(first,[B::a]),B::a)
    val p = second.proposals.get(B::a).head()
    val rolled = decide(second,B::a,p,false)
    val retry = round(rolled,[B::a])
    val reproduced = turn(turn(retry,B::a),B::a)
    val replay = accept(reproduced,B::a)
    val closed = cancel(second,B::a)
    val flight = issue(init(11),[B::a,B::b],0)
    val canceled = cancel(flight,B::a)
    val late = retire(signal(canceled,flight.flight.head().ticket))
    val advancing = issue(first,[B::a],0)
    val malformed = retire(notice(advancing,advancing.flight.head().ticket,[]))
    assert(and {
      paused.jobs.get(B::a).head().cursor==1,paused.accounts==pair.accounts,
      draw(claimed,B::a,firstTry.bound.orig,firstTry.cursor)==claimed,
      decide(drift,B::a,firstProposal,true)==drift,
      rolled.accounts.get(B::a).live==0,rolled.batch.rows.get(B::a).cursor==0,
      reproduced.proposals.get(B::a).head().token==firstProposal.token,
      reproduced.proposals.get(B::a).head().bound.orig!=firstProposal.bound.orig,
      decide(reproduced,B::a,firstProposal,true)==reproduced,
      replay.batch.rows.get(B::a).staging==first.batch.rows.get(B::a).staging,replay.accounts==first.accounts,
      decide(replay,B::a,p,true)==replay,decide(closed,B::a,p,true)==closed,closed.accounts.get(B::a).live==0,
      late.flight==[],late.jobs.get(B::a)==[],late.jobs.get(B::b).length()==1,late.accounts==canceled.accounts,
      malformed.flight==[],malformed.batch.rows.get(B::a).phase==B::RowError,malformed.accounts.get(B::a).live==0,
      malformed.accounts.get(B::b)==first.accounts.get(B::b)
    })
  }
  run sampledPeerProgressTest = {
    val pair = round(init(99),[B::a,B::b])
    val stuck = 1.to(9).fold(pair,(u,_)=>turn(u,B::a))
    val two = service(round(service(stuck,B::b),[B::b]),B::b)
    val writers = B::both.mapBy(id=>W::attachWith(two.batch,id,1,10+id,T::frame))
    val flushed = T::flush({batch:two.batch,writers:writers},B::b)
    val three = service(round(two.with("batch",flushed.batch),[B::b]),B::b)
    val four = service(round(three,[B::b]),B::b)
    val done = T::flush(W::nextCutWith(flushed.with("batch",four.batch),B::b,T::frame),B::b)
    assert(and {
      stuck.accounts.get(B::a).live==0,stuck.jobs.get(B::a).head().cursor==9,workers(stuck)==0,
      four.jobs.get(B::a)==stuck.jobs.get(B::a),four.accounts.get(B::b)=={policy:17,stream:22,live:5,sealed:5},
      done.batch.rows.get(B::b).sent==4,done.writers.get(B::b).accepted==[100,97,116,97,58,32,44,49,50,93,10,10],
      // With one shared cursor B could read A's accepted zero instead of its own five. Both IDs are legal.
      reference(stuck.jobs.get(B::b).head().bound.mask,0)==0,reference(stuck.jobs.get(B::b).head().bound.mask,5)==193
    })
  }
  pure def edges(s: S): Set[S] = B::both.fold(Set(),(ss,id) =>
    if (s.borrowed.get(id)!=[]) ss.union(Set(workerReturn(s,id)))
    else if (s.jobs.get(id)!=[]) ss.union(Set(claim(s,id)))
    else if (s.proposals.get(id)!=[]) ss.union(Set(accept(s,id))) else ss)
  run sampledActorOrdersTest = {
    val start = round(init(11),[B::b,B::a])
    val levels = 1.to(9).fold([Set(start)],(history,_)=>history.append(
      history[history.length()-1].fold(Set(),(acc,u)=>acc.union(edges(u)))))
    val states = levels.foldl(Set(),(acc,level)=>acc.union(level))
    val goal = finishPair(start)
    assert(and {
      states.size()==24,levels[8]==Set(goal),levels[9]==Set(),states.filter(u=>edges(u)==Set())==Set(goal),
      states.forall(u=>workers(u)<=7 and edges(u).subseteq(states) and not(edges(u).contains(u))),
      goal.accounts.get(B::a).live==2,goal.accounts.get(B::b).live==1,
    })
  }
  run sampledBorrowTest = {
    val pair = round(init(11),[B::a,B::b])
    val both = claim(claim(pair,B::a),B::b)
    val cancelled = cancel(both,B::a)
    val peer = accept(workerReturn(cancelled,B::b),B::b)
    val old = pair.jobs.get(B::a).head()
    val freed = draw(peer,B::a,old.bound.orig,old.cursor)
    assert(and {
      workers(both)==2,cancelled.jobs.get(B::a)==[],cancelled.borrowed.get(B::a)==[old],
      peer.batch.rows.get(B::b).pieces==1,workers(peer)==1,peer.batch.fifo==[],
      workers(freed)==0,freed.borrowed.get(B::a)==[],freed.jobs.get(B::a)==[],freed.accounts==peer.accounts,
      draw(freed,B::a,old.bound.orig,old.cursor)==freed,
    })
  }
  run sampledWordLawTest = {
    val allWords = 0.to(7)
    val accepted = allWords.filter(w=>w<8/6*6)
    val one = [(4,3)]
    assert(and {
      0.to(5).forall(u=>accepted.filter(w=>w%6==u).size()==1),
      allWords.filter(w=>w%6==0).size()==2,allWords.filter(w=>w%6==2).size()==1,
      // Same greedy winner, different sampled ID at the same accepted word.
      selectBin([(0,1),(1,2)],3%3)==0,selectBin([(0,1),(1,4)],3%5)==1,
      allWords.filter(w=>w<8/3*3).forall(w=>selectBin(one,w%3)==4),
      // A counter advanced past the singleton draw can change the next ID.
      selectBin([(2,1),(3,2)],word(22,3)%3)!=selectBin([(2,1),(3,2)],word(22,4)%3),
    })
  }
  run sampledProjectionTest = {
    val initial = withPolicy(11,true)
    val ab = round(initial,[B::a,B::b])
    val ba = round(initial,[B::b,B::a])
    val split = issue(issue(initial,[B::a],0),[B::b],1)
    val early = signal(split,split.flight[1].ticket)
    val bothReady = retire(retire(signal(early,split.flight[0].ticket)))
    val first = finishPair(ab)
    val repacked = round(first,[B::b,B::a])
    val final = finishPair(repacked)
    val a = ab.jobs.get(B::a).head()
    val b = ab.jobs.get(B::b).head()
    val twoIds = a.bound.mask.with("allowed",Set(0,193))
    val serial = denseTableTickets(twoIds)
    val local = scoreShards(twoIds).foldl([], (xs,ts)=>{
      val top = peak(ts.foldl([], (ys,t)=>ys.append(scoreLevel(B::a,t))))
      ts.foldl(xs,(bins,t)=>bins.append((t,atPeak(B::a,t,top))))
    })
    assert(and {
      Set(ab,ba,bothReady,repacked).forall(s=>B::both.forall(id=>{
        val j = s.jobs.get(id).head()
        val oracle = denseTableTickets(j.bound.mask)
        oracle.length()==j.massTotal and oracle.indices().forall(u=>sharded(j,u)==oracle[u])
      })),
      finishPair(ba).batch.rows==first.batch.rows,finishPair(bothReady).accounts==first.accounts,
      a.massTotal==7,b.massTotal==7,sharded(a,3)==193,
      serial==[0,0,193,193,193,193],local==[(0,4),(193,4)],
      3<8/serial.length()*serial.length() and 3<8/weight(local)*weight(local),
      serial[3%serial.length()]==193,selectBin(local,3%weight(local))==0,
      atPeak(B::a,193,scoreLevel(B::b,193))==0,atPeak(B::a,193,scoreLevel(B::a,255))==0,
      final.batch.rows.get(B::a).outbox.foldl([], (xs,x)=>xs.append(x.value))==[0,4],
      final.batch.rows.get(B::b).outbox.foldl([], (xs,x)=>xs.append(x.value))==[193,2],
      final.accounts.get(B::a).sealed==3,final.accounts.get(B::b).sealed==2,
    })
  }
  run sampledProjectionSplitTest = {
    val initial = withPolicy(11,true)
    val afterB = service(round(initial,[B::b]),B::b)
    val entries = afterB.batch.catalog.entries.foldl([], (xs,e) =>
      xs.append({ ...e,binary:e.binary+40,kind:H::GatheredMass({policy:18,maxMass:4,accumulator:12,zeroGapMass:4,stateOnly:true}) }))
    val limited = afterB.with("batch",afterB.batch.with("catalog",afterB.batch.catalog.with("entries",entries)))
    val refused = issue(limited,[B::a,B::b],1)
    val single = round(refused,[B::b])
    val done = service(single,B::b)
    assert(and {
      // A has four IDs; B's new mask has two. Their conservative sums fit
      // 16 and 8 respectively. The second binary has only 12 units available.
      refused==limited,issue(refused,[B::a],0)==limited,single.jobs.get(B::b).length()==1,
      done.batch.rows.get(B::a)==limited.batch.rows.get(B::a),done.accounts.get(B::a)==limited.accounts.get(B::a),
      done.batch.rows.get(B::b).outbox.foldl([], (xs,x)=>xs.append(x.value))==[193,2],done.accounts.get(B::b).sealed==2,
    })
  }
  run sampledStateOnlyTest = {
    val first = finishPair(round(withPolicy(11,true),[B::a,B::b]))
    val pending = issue(first,[B::b,B::a],1)
    val command = pending.flight.head()
    val b = command.rows[0]
    val a = command.rows[1]
    val original = signal(pending,command.ticket)
    val good = retire(original)
    val done = finishPair(good)
    val observed = issue(first.with("hiddenReaders",Set(B::a)),[B::b,B::a],1)
    val projected = signal(observed,observed.flight.head().ticket)
    val failed = retire(notice(pending,command.ticket,[MassImage(tableImage(b.mask)),Failed]))
    val swapped = retire(notice(pending,command.ticket,[StateUpdated(a.orig),StateUpdated(b.orig)]))
    val late = retire(signal(cancel(pending,B::a),command.ticket))
    assert(and {
      a.mask.allowed==Set(4),a.fixedMass==[4],b.fixedMass==[],
      retire(pending)==pending,turn(pending,B::a)==pending,pending.accounts==first.accounts,
      original.flight.head().images==[MassImage(tableImage(b.mask)),StateUpdated(a.orig)],
      projected.flight.head().images==[MassImage(tableImage(b.mask)),MassImage(tableImage(a.mask))],
      finishPair(retire(projected)).accounts==done.accounts,finishPair(retire(projected)).batch.rows==done.batch.rows,
      good.accounts==first.accounts,good.jobs.get(B::a).head().massTotal==4,
      done.accounts.get(B::a).sealed==first.accounts.get(B::a).live+1,
      done.batch.rows.get(B::a).outbox.foldl([], (xs,x)=>xs.append(x.value))==[0,4],
      failed.jobs.get(B::a)==[] and failed.batch.rows.get(B::a).phase==B::RowError,
      failed.accounts.get(B::a).live==failed.accounts.get(B::a).sealed,failed.jobs.get(B::b).length()==1,
      swapped.jobs.get(B::a)==[] and swapped.jobs.get(B::b)==[],
      late.jobs.get(B::a)==[] and late.jobs.get(B::b).length()==1,
    })
  }
}
