// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
module sampled_family_draw {
  import branch_sampling as S from "./branch_sampling"
  import structured_batch as B from "./structured_batch"
  import structured_row as R from "./structured_row"
  import token_piece_wave as T from "./token_piece_wave"
  import structured_writer as W from "./structured_writer"

  type Bins = List[(int,int)]
  type Ring = { hi: Bins, lo: Bins }
  type Result = Selected((int,int)) | Spill((Ring,int)) | Unsupported
  type Reply = { orig: R::Origin, stream: int, start: int, result: Result }
  type Packet = { ticket: (int,int,int), replies: List[Reply], heads: int }
  pure val window = 2

  // Checked profile 18 has a branch-constant additive offset in integer
  // level space. Equal completed masks in the same version have equal bins.
  pure def eligible(a: S::Bound,b: S::Bound): bool =
    a.policy==18 and a.policy==b.policy and a.orig.key.ctx==b.orig.key.ctx and
    a.orig.key.step==b.orig.key.step and a.mask.allowed==b.mask.allowed and a.fixedMass==b.fixedMass

  pure def build(r: S::Bound): Ring = {
    val sorted = S::ids.select(t=>r.mask.allowed.contains(t))
    val pivot = sorted.length()/2
    val hi = sorted.slice(pivot,sorted.length())
    val lo = sorted.slice(0,pivot)
    val top = S::peak(hi.concat(lo).foldl([], (xs,t)=>xs.append(S::scoreLevel(r.orig.key.row,t))))
    def weigh(ts: List[int]): Bins = ts.foldl([], (xs,t)=>xs.append((t,if (r.fixedMass==[]) S::atPeak(r.orig.key.row,t,top) else r.fixedMass.head())))
    {hi:weigh(hi),lo:weigh(lo)}
  }
  pure def rank(lo: int,hi: int,u: int): int = if (u<lo) hi+u else u-lo
  pure def decide(view: Ring,words: List[int],start: int): Result = {
    val hi = S::weight(view.hi)
    val lo = S::weight(view.lo)
    val m = hi+lo
    if (m<=0 or m>8) Unsupported else {
      val hits = range(0,words.length()).select(i=>words[i]<8/m*m)
      if (hits==[]) Spill((view,start+words.length())) else {
        val i = hits.head()
        val u = words[i]%m
        Selected((S::selectBin(view.hi.concat(view.lo),rank(lo,hi,u)),start+i+1))
      }
    }
  }
  pure def preview(stream: int,start: int,fuel: int): List[int] =
    range(0,fuel).foldl([], (xs,i)=>xs.append(S::word(stream,start+i)))
  pure def certain(words: List[int]): bool = words.indices().exists(i=>words[i]<5)
  // Atomic model admission. Spill cells are private to their branch until its
  // pending sample completes. 'free' is the number still unreserved at issue.
  pure def mayIssue(s: S::S,pack: List[int],fuel: int,free: int): bool =
    pack.foldl(0,(n,id)=>{
      val a = s.accounts.get(id)
      n+(if (certain(preview(a.stream,a.live,fuel))) 0 else 1)
    })<=free
  pure def admit(s: S::S,pack: List[int],slot: int,fuel: int,free: int): S::S =
    if (fuel==window and pack.indices().forall(i=>B::both.contains(pack[i]) and
        s.accounts.get(pack[i]).policy==18) and mayIssue(s,pack,fuel,free)) S::issue(s,pack,slot) else s

  // Intern immutable bins only within this original command. The fixture
  // counts materializations. Each ordinal retains its own branch tape.
  pure def packet(c: S::Flight,fuel: int): Packet = {
    val made = c.rows.foldl(({ views: List(), keys: List(), answers: List() }), (acc,r)=>{
      val found = range(0,acc.keys.length()).select(i=>eligible(acc.keys[i],r))
      val fresh = found==[]
      val view = if (fresh) build(r) else acc.views[found.head()]
      val result = decide(view,preview(r.stream,r.start,fuel),r.start)
      {views:if (fresh) acc.views.append(view) else acc.views,
       keys:if (fresh) acc.keys.append(r) else acc.keys,
       answers:acc.answers.append({orig:r.orig,stream:r.stream,start:r.start,result:result})}
    })
    {ticket:c.ticket,replies:made.answers,heads:made.views.length()}
  }

  // Successful terminal observation at the original FIFO head only. The
  // host uses its own row descriptor. A corrupt current reply aborts its cut.
  pure def stop(s: S::S,b: S::Bound): S::S = {
    val id = b.orig.key.row
    val a = s.accounts.get(id)
    { ...s,batch:B::updateRow(s.batch,id,B::stopCut(s.batch.rows.get(id))),accounts:s.accounts.set(id,a.with("live",a.sealed)) }
  }
  pure def retire(s: S::S,p: Packet,terminal: bool): S::S =
    if (not(terminal) or s.flight==[] or s.batch.fifo==[]) s else {
      val c = s.flight.head()
      if (p.ticket!=c.ticket or p.ticket!=B::commandKey(s.batch.fifo.head())) s else {
        val freed = { ...s,flight:s.flight.tail(),batch:s.batch.with("fifo",s.batch.fifo.tail()) }
        range(0,c.rows.length()).foldl(freed,(u,i)=>{
          val b = c.rows[i]
          val id = b.orig.key.row
          val row = u.batch.rows.get(id)
          if (not(S::same(u,b)) or row.phase!=B::Decoding) u
          else if (p.replies.length()!=c.rows.length()) stop(u,b) else {
            val a = p.replies[i]
            if (a.orig!=b.orig or a.stream!=b.stream or a.start!=b.start) stop(u,b) else match a.result {
              Unsupported => stop(u,b) |
              Selected(hit) => if (not(b.mask.allowed.contains(hit._1)) or hit._2<=b.start or hit._2>b.start+window) stop(u,b) else
                { ...u,batch:B::updateRow(u.batch,id,B::candidate(row,b.orig,hit._1)),
                  proposals:u.proposals.set(id,[{bound:b,finish:hit._2,token:hit._1}]) } |
              Spill(rest) => {
                val parts = [rest._1.lo,rest._1.hi]
                val sums = S::summaries(parts)
                val m = sums[0]+sums[1]
                if (m<=0 or m>8 or rest._2!=b.start+window) stop(u,b) else {
                  val job = {bound:b,parts:parts,sums:sums,massTotal:m,limit:8/m*m,cursor:rest._2}
                  { ...u,batch:B::updateRow(u.batch,id,row.with("phase",B::Drawing)),jobs:u.jobs.set(id,[job]) }
                }
              }
            }
          }
        })
      }
    }
  pure def round(s: S::S,pack: List[int],fuel: int,free: int): S::S = {
    val issued = admit(s,pack,0,fuel,free)
    if (issued==s) s else retire(issued,packet(issued.flight.head(),fuel),true)
  }
  pure def adoptBoth(s: S::S): S::S = S::accept(S::accept(s,B::a),B::b)

  run familyProducerTest = {
    val s = admit(S::withPolicy(11,true),[B::a,B::b],0,2,0)
    val c = s.flight.head()
    val a = c.rows[0]
    val b = c.rows[1]
    val p = packet(c,window)
    assert(and {
      p.heads==1,p.replies[0].result==Selected((0,2)),p.replies[1].result==Selected((193,1)),
      not(eligible(a,b.with("mask",b.mask.with("allowed",Set(0))))),
      not(eligible(a,b.with("orig",b.orig.with("key",b.orig.key.with("ctx",b.orig.key.ctx.with("weights",0))))))
    })
  }
  // A union of raw scores can serve two different eligible peaks.
  run familyOverlapTest = {
    val issued = S::issue(S::withPolicy(11,true),[B::a,B::b],0)
    val rows = issued.flight.head().rows
    val a = rows[0].mask.with("allowed",Set(0,66))
    val b = rows[1].mask.with("allowed",Set(0,193))
    val unionIds = a.allowed.union(b.allowed)
    val scores = unionIds.mapBy(t=>S::scoreLevel(B::a,t))
    def image(m: R::Mask): Bins = {
      val ids = S::ids.select(t=>m.allowed.contains(t))
      val top = S::peak(ids.foldl([], (xs,t)=>xs.append(scores.get(t))))
      ids.foldl([], (xs,t)=>xs.append((t,[4,2,1][top-scores.get(t)])))
    }
    val left = image(a)
    val right = image(b)
    assert(and {
      scores.keys().size()==3,a.allowed.size()+b.allowed.size()==4,
      left==[(0,4),(66,2)],right==[(0,2),(193,4)],
      Set((a,left),(b,right)).forall(pair=>range(0,S::weight(pair._2)).indices().forall(u=>
        S::selectBin(pair._2,u)==S::denseTableTickets(pair._1)[u])),
      S::selectBin(left,3)==0,S::selectBin(right,3)==193
    })
  }
  run familySharedDrawTest = {
    val initial = S::withPolicy(11,true)
    val first = admit(initial,[B::a,B::b],0,2,0)
    val p = packet(first.flight.head(),2)
    val rows = first.flight.head().rows
    val a = rows[0]
    val b = rows[1]
    val picked = retire(first,p,true)
    val adopted = adoptBoth(picked)
    val second = admit(adopted,[B::b,B::a],0,2,1)
    val q = packet(second.flight.head(),2)
    val done = adoptBoth(retire(second,q,true))
    val ref1 = S::finishPair(S::round(initial,[B::a,B::b]))
    val ref2 = S::finishPair(S::round(ref1,[B::b,B::a]))
    assert(and {
      a.stream!=b.stream,eligible(a,b),p.heads==1,q.heads==2,
      S::denseTableTickets(a.mask)==S::denseTableTickets(b.mask),
      p.replies[0].result==Selected((0,2)),p.replies[1].result==Selected((193,1)),
      picked.accounts==initial.accounts,done.accounts==ref2.accounts,done.batch.rows==ref2.batch.rows,
      done.accounts.get(B::a).sealed==3,done.accounts.get(B::b).sealed==2,
      retire(second,p,true)==second,retire(second,q,false)==second,
      not(eligible(a,b.with("mask",b.mask.with("allowed",Set(0))))),
      not(eligible(a,b.with("orig",b.orig.with("key",b.orig.key.with("ctx",b.orig.key.ctx.with("weights",0))))))
    })
  }

  run familyResidenceTest = {
    val s = S::withPolicy(99,true)
    val pack = [B::a,B::b]
    val safe = round(s,pack,2,1)
    val j = safe.jobs.get(B::a).head()
    val turn = S::turn(safe,B::a)
    val first = S::accept(turn,B::b)
    val second = S::accept(round(first,[B::b],2,0),B::b)
    val writers = B::both.mapBy(id=>W::attachWith(second.batch,id,1,10+id,T::frame))
    val flushed = T::flush({batch:second.batch,writers:writers},B::b)
    val solo = round(s,[B::b],2,0)
    assert(and {
      admit(s,pack,0,2,0)==s,solo.proposals.get(B::b).head().token==193,
      j.cursor==2,turn.jobs.get(B::a).head().cursor==3,turn.accounts.get(B::a).live==0,
      safe.flight==[],safe.batch.fifo==[],S::workers(turn)==0,second.jobs.get(B::a)==turn.jobs.get(B::a),
      second.accounts.get(B::b).sealed==2,flushed.batch.rows.get(B::b).sent==2,
      flushed.writers.get(B::b).accepted==[100,97,116,97,58,32,91,49,50,10,10]
    })
  }

  run familyOwnerTest = {
    val s = admit(S::withPolicy(11,true),[B::a,B::b],0,2,0)
    val p = packet(s.flight.head(),2)
    val a = p.replies[0]
    val b = p.replies[1]
    val killed = S::cancel(s,B::a)
    val late = retire(killed,p,true)
    val good = retire(s,p,true)
    val bad = retire(s,p.with("replies",[a,b.with("orig",a.orig)]),true)
    val past = retire(s,p.with("replies",[a,b.with("result",Selected((193,3)))]),true)
    assert(and {
      late.jobs.get(B::a)==[],late.proposals.get(B::a)==[],late.batch.rows.get(B::a)==killed.batch.rows.get(B::a),
      late.proposals.get(B::b)==good.proposals.get(B::b),
      bad.proposals.get(B::b)==[],bad.accounts.get(B::b).live==0,
      past.proposals.get(B::b)==[],past.accounts.get(B::b).live==0,
      retire(good,p,true)==good
    })
  }

  run familyEnvelopeTest = {
    val views = [{hi:[(193,4)],lo:[(0,2)]},{hi:[(193,3)],lo:[(0,2)]}]
    val tapes = 0.to(7).tuples(0.to(7))
    assert(and {
      tapes.forall(t=>{
        val xs = [t._1,t._2]
        certain(xs)==1.to(8).forall(m=>xs.indices().exists(i=>xs[i]<8/m*m))
      }),
      decide(views[0],[5,0],0)==Selected((193,1)),
      decide(views[1],[5,0],0)==Selected((0,2)),
      decide(views[0],[7,0],3)==Selected((0,5)),
      decide(views[0],[7,7],3)==Spill((views[0],5)),
      decide({hi:[(1,0)],lo:[]},[0],0)==Unsupported,
      decide({hi:[(1,9)],lo:[]},[0],0)==Unsupported
    })
  }
}
