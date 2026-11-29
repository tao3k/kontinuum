// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
module terminal_family {
  import late_mask_head as H from "./late_mask_head"
  import greedy_score_return as G from "./greedy_score_return"

  type Ticket = (int,int,int)
  type Pair = (int,int)
  type Cut = {plan:int,pos:int,x:Pair,kv:List[int]}
  type Client = {actor:int,wait:int,cut:Cut,child:(int,List[int]),mask:Set[int]}
  pure def row(actor:int,wait:int,past:List[int],x:Pair,mask:Set[int]): Client = {
    val written=past.append(x._1)
    {actor:actor,wait:wait,cut:{plan:8,pos:past.length(),x:x,kv:written},child:(actor,written),mask:mask}
  }
  pure def raw(c:Cut): Pair = (c.x._1,c.x._2+c.kv.foldl(0,(z,v)=>2*z+v))
  pure def normalized(c:Cut): Pair = (3*raw(c)._1,raw(c)._2)
  // Positive binary32 words in increasing order, including ties. The
  // independent oracle always computes all eligible words from the row.
  pure def score(h:Pair,t:int): int = 1065353216+(if (t==0) h._1 else if (t==1) h._2 else 7)
  pure def reference(h:Pair,m:Set[int]): int = G::serial(3,m,t=>score(h,t),[2,1,0])
  pure val old=Set(0,1)
  pure val allIds=Set(0,1,2)
  pure val b=row(20,80,[0],(2,3),old)
  pure val lead:Ticket=(3,0,7)
  pure val bNext:Ticket=(3,0,8)
  pure val replay:Ticket=(3,1,9)
  pure val nextScratch=normalized(row(20,81,[0],(5,2),old).cut)
  // -1 is the checked empty outcome. Failure and token adoption have
  // different state effects. An unseen singleton can still contain a NaN.
  pure def answer(prior:Set[int],winner:int,m:Set[int]): List[int] =
    if (m==Set()) [-1]
    else if (winner<0 or not(prior.contains(winner)) or not(m.subseteq(prior))) []
    else if (m.contains(winner)) [winner]
    else if (m.size()==1) [m.fold(-1,(unused,t)=>t)] else []
  type Verdict = {word:int,children:List[(int,List[int])]}
  pure def verdict(t:int,c:Client): Verdict = {word:t,children:if (t>=0) [c.child] else []}
  type Family = {cut:Cut,id:int,recipe:List[Cut],value:List[Pair],job:List[Ticket],
    jobs:int,live:int->Client,pending:int->Client,done:(int,int)->Verdict}

  // A successful original retirement. Eager captures its typed value
  // before the shared scratch is lent to B2. Lazy retains the frozen cut.
  pure def openFamily(eager:bool,reported:Ticket,clients:int->Client): List[Family] =
    if (reported!=lead) [] else [{
      cut:b.cut,id:reference(normalized(b.cut),old),
      recipe:if (eager) [] else [b.cut],value:if (eager) [normalized(b.cut)] else [],
      job:[],jobs:0,live:clients,pending:Map(),done:Map()}]
  pure def current(s:Family,c:Client): bool =
    s.live.keys().contains(c.actor) and s.live.get(c.actor)==c and not(s.done.keys().contains((c.actor,c.wait)))
  pure def adopt(s:Family,c:Client,t:int): Family =
    if (not(current(s,c))) s else s.with("done",s.done.put((c.actor,c.wait),verdict(t,c)))
  pure def visit(s:Family,c:Client): Family =
    if (not(current(s,c)) or c.cut!=s.cut) s else {
      val path=H::headRoute(old,s.id,c.mask)
      val answered=answer(old,s.id,c.mask)
      if (answered!=[]) adopt(s,c,answered.head())
      else if (s.value!=[]) adopt(s,c,H::result(path,c.mask,3,t=>score(s.value.head(),t)))
          else if (s.recipe!=[c.cut]) s else {
            val joined=s.with("pending",s.pending.put(c.actor,c))
            if (s.job!=[]) joined else {...joined,job:[replay],jobs:s.jobs+1}
          }
    }
  pure def complete(s:Family,t:Ticket): Family =
    if (s.job!=[t]) s else {...s,value:[normalized(s.recipe.head())],job:[],recipe:[]}
  // Retirement publishes data. Only a subsequent turn on the subscriber's
  // home actor can take a notification and retire its original branch wait.
  pure def ownerWake(s:Family,c:Client): Family =
    if (s.value==[] or not(s.pending.keys().contains(c.actor)) or s.pending.get(c.actor)!=c) s else {
      val kept=s.pending.keys().exclude(Set(c.actor)).mapBy(k=>s.pending.get(k))
      visit(s.with("pending",kept),c)
    }
  pure def replaceOwner(s:Family,c:Client): Family = s.with("live",s.live.put(c.actor,c))
  pure def original(c:Client): Verdict = verdict(reference(normalized(c.cut),c.mask),c)

  // All score images consistent with the *same signed return*, including
  // tied words and an unseen NaN. Ask the serial oracle what the receipt
  // determines before looking at the candidate algorithm.
  run familyInformationTest = {
    val prior=Set(0,1,2)
    val tokens=0.to(3)
    val alphabet=Set(0,1065353216,1073741824,G::inf+1)
    val images=tuples(alphabet,alphabet,alphabet,alphabet).map(p=>[p._1,p._2,p._3,p._4])
    val witnesses=images.filter(ws=>G::serial(4,prior,t=>ws[t],[0,1,2,3])==0)
    assert(tokens.powerset().forall(m=>{
      val outcomes=witnesses.map(ws=>G::serial(4,m,t=>ws[t],[0,1,2,3]))
      val inferred=answer(prior,0,m)
      if (outcomes.size()==1) inferred.length()==1 and outcomes.contains(inferred.head())
      else inferred==[]
    }))
  }

  // Admission may drop *both* backups only under a sound envelope for
  // every later completed mask. All subsets of this clean two-ID support fit.
  pure def mayDrop(s:Family,masks:Set[Set[int]]): bool =
    masks.forall(m=>answer(old,s.id,m)!=[])
  pure def coveredBounds(prior:Set[int],w:int,lo:Set[int],hi:Set[int]): bool =
    lo.subseteq(hi) and w>=0 and prior.contains(w) and hi.subseteq(prior) and
      (lo.contains(w) or hi.exclude(Set(w)).size()<=1)
  run familyEnvelopeTest = {
    val a=row(30,90,[0],(2,3),Set(1))
    val s=openFamily(false,lead,Map(a.actor->a)).head()
    val bare=s.with("recipe",[])
    val masks=0.to(3).powerset()
    val prior=Set(0,1,2)
    assert(and {
      mayDrop(s,old.powerset()) and not(mayDrop(s,old.powerset().union(Set(Set(2))))),
      visit(bare,a).done.get((a.actor,a.wait))==original(a) and visit(bare,a).jobs==0,
      answer(old,-2,Set(1))==[] and answer(old,s.id,Set())==[-1],
      tuples(masks,masks).forall(p=>{
        val allowed=masks.filter(m=>p._1.subseteq(m) and m.subseteq(p._2))
        coveredBounds(prior,0,p._1,p._2)==(allowed!=Set() and allowed.forall(m=>answer(prior,0,m)!=[]))
      }),
    })
  }

  run familyDemandTest = assert(Set(false,true).forall(eager=>
    tuples(allIds.powerset(),allIds.powerset(),Set(false,true),Set(false,true)).forall(test=>{
      val a=row(30,90,[0],(2,3),test._1)
      val d=row(40,91,[0],(2,3),test._2)
      val first=if (test._3) a else d
      val second=if (test._3) d else a
      val start=openFamily(eager,lead,Map(a.actor->a,d.actor->d)).head()
      val joined=visit(start,first)
      val mid=if (test._4) complete(joined,replay) else joined
      val both=visit(mid,second)
      val published=complete(both,replay)
      val end=ownerWake(ownerWake(published,second),first)
      val needs=Set(a.mask,d.mask).exists(m=>m.contains(2))
      and {
        published.done==both.done and end.done==Map((a.actor,a.wait)->original(a),(d.actor,d.wait)->original(d)),
        end.jobs==(if (eager or not(needs)) 0 else 1),
        complete(end,replay)==end and visit(end,first)==end,
      }
    })))

  run familyCustodyTest = {
    val a=row(30,90,[0],(2,3),allIds)
    val d=row(40,91,[0],(2,3),Set(1,2))
    val owners=Map(a.actor->a,d.actor->d)
    val eager=openFamily(true,lead,owners).head()
    val lazy=openFamily(false,lead,owners).head()
    val joined=visit(visit(lazy,a),d)
    val changed=row(a.actor,a.wait+1,[4],(2,3),old)
    val replaced=replaceOwner(joined,changed)
    val bothGone=replaceOwner(replaced,row(d.actor,d.wait+1,[0],(2,3),old))
    val orphan=ownerWake(ownerWake(complete(bothGone,replay),d),a)
    val returned=complete(replaced,replay)
    val ended=ownerWake(ownerWake(returned,d),a)
    val wrong:Ticket=(replay._1,replay._2,replay._3+1)
    assert(and {
      openFamily(true,bNext,owners)==[] and complete(replaced,wrong)==replaced,
      bothGone.job==[replay] and bothGone.recipe==[b.cut] and
        orphan.job==[] and orphan.recipe==[] and orphan.done==Map() and complete(orphan,replay)==orphan,
      returned.done==Map() and ended.done==Map((d.actor,d.wait)->original(d)) and ended.jobs==1 and ended.job==[] and ended.recipe==[],
      visit(ended,a)==ended and visit(ended,changed)==ended,
      original(changed).word!=lazy.id and changed.cut.pos==b.cut.pos and changed.cut.x==b.cut.x,
      reference(raw(b.cut),old)!=lazy.id and reference(nextScratch,allIds)!=original(a).word,
      visit(eager,a).done.get((a.actor,a.wait))==original(a),
      joined.recipe==[b.cut] and replaced.recipe==joined.recipe and a.child!=d.child,
    })
  }
}
