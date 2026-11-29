// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
module ranked_prompt {
  import prompt_admission as P from "./prompt_admission"
  import structured_batch as B from "./structured_batch"
  import structured_fixture as F from "./structured_fixture"
  import causal_chunk as C from "./causal_chunk"
  import mask_notification as N from "./mask_notification"

  // Order is the effective ascending, distinct native priority. Byte atoms
  // in the fixture have their ASCII ID. Real providers bind the loaded map.
  type Rule = (int,int,int)
  type Image = {tokenizer:int, policy:int, rules:List[Rule]}
  pure val rules:List[Rule]=[(98,99,170),(97,98,171),(97,170,172),(171,171,173),(97,97,174),(32,97,175)]
  pure val image:Image={tokenizer:3,policy:7,rules:rules}
  pure def ordered(rs:List[Rule]): bool = rs.indices().forall(i=>rs.indices().forall(j=>
    j<i or (rs[j]._3!=rs[i]._1 and rs[j]._3!=rs[i]._2)))

  // Whole-chunk reference. Inspect all adjacent pairs at each rescan.
  // Equal priority retains the leftmost pair. The length falls per merge.
  pure def native(rs:List[Rule],xs:List[int]): (List[int],int) = {
    val out=range(0,xs.length()).foldl((xs,0,false),(s,_)=>{
      val ids=s._1
      if (s._3 or ids.length()<2) s else {
        val winner=range(0,ids.length()-1).foldl((rs.length(),-1),(best,i)=>
          range(0,rs.length()).foldl(best,(cur,k)=>if (k<cur._1 and rs[k]._1==ids[i] and rs[k]._2==ids[i+1]) (k,i) else cur))
        val probes=s._2+ids.length()-1
        if (winner._2<0) (ids,probes,true) else {
          val i=winner._2
          (ids.slice(0,i).append(rs[winner._1]._3).concat(ids.slice(i+2,ids.length())),probes,false)
        }
      }
    })
    (out._1,out._2)
  }
  type Stream = {ids:List[int],held:List[bool],visits:int}
  pure def empty(rs:List[Rule]): List[bool] = rs.foldl([], (v,_)=>v.append(false))
  pure def feed(rs:List[Rule],initial:List[bool],xs:List[int],close:bool): Stream =
    range(0,rs.length()).foldl({ids:xs,held:initial,visits:0},(s,k)=>{
      val r=rs[k]
      val stage=s.ids.foldl((List(),s.held[k]),(p,t)=>{
        if (p._2 and t==r._2) (p._1.append(r._3),false)
        else {
          val flushed=if (p._2) p._1.append(r._1) else p._1
          if (t==r._1) (flushed,true) else (flushed.append(t),false)
        }
      })
      {ids:if (close and stage._2) stage._1.append(r._1) else stage._1,
       held:s.held.replaceAt(k,not(close) and stage._2),visits:s.visits+s.ids.length()}
    })
  pure def fresh(im:Image,xs:List[int],eof:bool): Stream = feed(im.rules,empty(im.rules),xs,eof)
  type Cut = {image:Image,bytes:List[int],s:Stream}
  pure def capture(im:Image,bytes:List[int]): Cut = {image:im,bytes:bytes,s:fresh(im,bytes,false)}
  pure def fromCut(k:Cut,suffix:List[int]): List[int] =
    k.s.ids.concat(feed(k.image.rules,k.s.held,suffix,true).ids)
  type Prepared={k:Cut,seed:List[List[int]]}
  // Producer-only. Search shortest first within an admitted work budget.
  // An empty optional means carry replay. [[]] is a certified empty seed.
  pure def prepare(k:Cut,limit:int): Prepared = {
    val seed=range(0,if (limit<k.bytes.length()) limit+1 else k.bytes.length()+1).foldl(List(),(found,n)=>{
      if (found!=[]) found else {
        val bytes=k.bytes.slice(k.bytes.length()-n,k.bytes.length())
        val check=capture(k.image,bytes).s
        if (check.ids==[] and check.held==k.s.held) [bytes] else []
      }
    })
    {k:k,seed:seed}
  }
  pure def resume(p:Prepared,suffix:List[int]): List[int] =
    if (p.seed==[]) fromCut(p.k,suffix)
    else p.k.s.ids.concat(native(p.k.image.rules,p.seed.head().concat(suffix))._1)
  pure def powers(alphabet:Set[int],n:int): Set[List[int]] =
    range(0,n).foldl(Set(List()),(words,_)=>words.fold(Set(),(out,w)=>out.union(alphabet.map(a=>w.append(a)))))
  run rankStreamTest = {
    val words=0.to(5).fold(Set(),(out,n)=>out.union(powers(Set(97,98,99),n)))
    val invalid=[(170,99,172),(97,98,170)]
    assert(and {
      words.size()==364, ordered(rules) and not(ordered(invalid)),
      words.forall(w=>0.to(w.length()).forall(i=>{
        val k=capture(image,w.slice(0,i))
        val finalIds=native(rules,w)._1
        begins(finalIds,0,k.s.ids) and fromCut(k,w.slice(i,w.length()))==finalIds
      })),
      native(invalid,[97,98,99])._1==[172] and feed(invalid,empty(invalid),[97,98,99],true).ids==[170,99],
      native(rules,[97,97,97])._1==[174,97] and fresh(image,[97,97,97],true).ids==[174,97],
    })
  }

  // Finite front-end for letters, digit 7, isolated spaces and two complete
  // specials starting at '<'. Invalid spellings decline. The ordinary
  // provider owns all other syntax. Full per-row segmentation occurs first.
  type Unit = Plain(List[int]) | Special(int)
  pure val letters=Set(97,98,99,120,122)
  pure val short=[60,120,62]
  pure val longSpecial=[60,120,62,33]
  pure def begins(xs:List[int],n:int,p:List[int]): bool =
    n>=0 and n+p.length()<=xs.length() and xs.slice(n,n+p.length())==p
  pure def parts(xs:List[int]): (bool,List[Unit]) = {
    val end=range(0,xs.length()).foldl((0,true,List()),(s,_)=>{
      val pos=s._1
      if (not(s._2) or pos==xs.length()) s
      else if (begins(xs,pos,longSpecial)) (pos+4,true,s._3.append(Special(202)))
      else if (begins(xs,pos,short)) (pos+3,true,s._3.append(Special(201)))
      else if (xs[pos]==55) (pos+1,true,s._3.append(Plain([55])))
      else if (letters.contains(xs[pos]) or xs[pos]==32) {
        val nextPos=range(pos+1,xs.length()).foldl(pos+1,(stop,i)=>
          if (stop==i and letters.contains(xs[i])) i+1 else stop)
        if (xs[pos]==32 and pos+1<xs.length() and xs[pos+1]==32) (pos,false,s._3)
        else (nextPos,true,s._3.append(Plain(xs.slice(pos,nextPos))))
      } else (pos,false,s._3)
    })
    (end._2 and end._1==xs.length(),end._3)
  }
  pure def serialUnits(rs:List[Rule],us:List[Unit]): List[int] =
    us.foldl([], (xs,u)=>match u {Plain(bytes)=>xs.concat(native(rs,bytes)._1) | Special(id)=>xs.append(id)})
  // Only a plugin-owned immutable cut is accepted. Unsupported cuts use
  // ordinary encoding. A cache lookup can share bytes across request leases;
  // adopting the assembled vector still needs the original job identity.
  pure def matches(im:Image,k:Cut,u:Unit): bool =
    im==k.image and ordered(im.rules) and (match u {Plain(bytes)=>begins(bytes,0,k.bytes) | Special(_)=>false})
  pure def preparedReport(im:Image,j:P::Job,p:Prepared,cap:int): List[P::Receipt] = {
    val us=parts(j.bytes)
    val k=p.k
    if (not(us._1) or cap<0 or im.tokenizer!=j.owner.ctx.tokenizer or im.policy!=j.policy) [] else {
      val ids=us._2.foldl([], (out,u)=>match u {
        Special(id)=>out.append(id) |
        Plain(bytes)=>out.concat(if (matches(im,k,u)) resume(p,bytes.slice(k.bytes.length(),bytes.length()))
            else native(im.rules,bytes)._1)
      })
      [{job:j,complete:ids.length()<=cap,ids:ids.slice(0,if (cap<ids.length()) cap else ids.length())}]
    }
  }
  pure def report(im:Image,j:P::Job,k:Cut,cap:int): List[P::Receipt] =
    preparedReport(im,j,{k:k,seed:[]},cap)
  pure val common=[122,122,97,98]
  pure val left=common.concat([99,55])
  pure val right=common.concat([120,55])
  pure val cut=capture(image,common)
  run rankBoundaryTest = {
    val s=P::start(F::regular,image.policy,left,right)
    val j=s.jobs.get(B::a)
    val old=capture(image,[97])
    val alt=image.with("rules",[(97,98,190)])
    val space=[97,32,97]
    val special=[122].concat(longSpecial)
    val fake=capture(image,[122,60,120,62])
    assert(and {
      cut.s.ids==[122,122] and cut.s.held==[true,true,false,false,false,false],
      fresh(image,common,true).ids==[122,122,171],
      report(image,j,cut,4).head().ids==[122,122,172,55],
      parts(space)._2==[Plain([97]),Plain([32,97])],
      native(rules,[97,32])._1.concat(native(rules,[97])._1)!=serialUnits(rules,parts(space)._2),
      parts([122].concat(short))._2==[Plain([122]),Special(201)],
      report(image,j.with("bytes",special),fake,2).head().ids==[122,202],
      not(matches(image,fake,parts(special)._2.head())), not(matches(alt,old,Plain([97,98]))),
      report(alt,j.with("bytes",[97,98]),old,1).head().ids==[190],
      report(image,j.with("bytes",[122,0,97]),cut,8)==[],report(image,j.with("policy",8),cut,8)==[],
      not(report(image,j,cut,3).head().complete),
    })
  }

  pure def lcp(x:List[int],y:List[int]): int = range(0,x.length()).foldl(0,(n,i)=>
    if (i==n and i<y.length() and x[i]==y[i]) i+1 else n)
  // The last prompt ID belongs to first decode. Compare the token image of
  // the resident, versioned state. A shared tokenizer cut cannot supply KV.
  type StateKey={weights:int,plan:int,stateLaw:int,arena:int,generation:int,start:int}
  pure def resident(k:StateKey,want:StateKey,saved:List[int],ids:List[int]): int =
    if (k!=want or ids==[]) 0 else lcp(saved,ids.slice(0,ids.length()-1))
  pure def row(pos:int,id:int): C::Row={cell:C::cell(52,pos),h:id}
  pure def advance(mem:C::Memory,args:List[(int,int,int)],id:int): C::State =
    args.select(a=>a._1==id).foldl({mem:mem,out:List()},(s,a)=>{
      val step=[0,1].foldl({mem:s.mem,out:[row(a._2,a._3)]},(layer,i)=>C::layer(C::table,i,layer.out,[0],Set(0),layer.mem))
      {mem:step.mem,out:s.out.concat(step.out)}
    })
  pure def reference(ids:List[int]): C::State =
    C::serial(range(0,ids.length()).foldl([], (rs,i)=>rs.append(row(i,ids[i]))))
  pure def sameState(s:C::State,ref:C::State,n:int): bool =
    0.to(n-1).forall(p=>Set(0,1).forall(l=>s.mem.get(C::addr(C::table,l,C::cell(52,p)))==
      ref.mem.get(C::key(l,C::cell(52,p))))) and s.out[s.out.length()-1]==ref.out[n-1]
  run rankPromptHandoffTest = {
    val s=P::start(F::regular,image.policy,left,right)
    val a=report(image,s.jobs.get(B::a),cut,8).head()
    val b=report(image,s.jobs.get(B::b),cut,8).head()
    val ready=P::accept(P::accept(s,b),a)
    val pf=B::issuePacked(ready.batch,[B::a,B::b],true)
    val packed=P::operands(ready,pf.fifo.head())
    val after=B::retire(B::returnPayload(pf,B::commandKey(pf.fifo.head()),[]))
    val dec=B::profileRound(after,7,8)
    val pending=P::operands(ready,dec.fifo.head())
    val key={weights:12,plan:7,stateLaw:1,arena:9,generation:4,start:0}
    val saved=b.ids.slice(0,3)
    val ca=resident(key,key,saved,a.ids)
    val cb=resident(key,key,saved,b.ids)
    val cache=advance(Map(),[(B::a,0,122),(B::a,1,122),(B::a,2,171)],B::a)
    // The shorter view stops at the certified cursor. Writes beyond it
    // target the new branch's private suffix. Each fork is a value snapshot.
    val work=packed.select(e=>e._2>=(if (e._1==B::a) ca else cb)).concat(pending)
    val ra=advance(cache.mem,work,B::a)
    val rb=advance(cache.mem,work,B::b)
    val corrupt=advance(cache.mem,pending,B::a)
    val changed=s.jobs.get(B::a).with("lease",99)
    val rebound=s.with("jobs",s.jobs.set(B::a,changed))
    val shortReport=report(image,s.jobs.get(B::a),cut,3).head()
    assert(and {
      ready==P::accept(P::accept(s,a),b) and P::accept(ready,a)==ready,
      P::accept(rebound,a)==rebound and P::accept(rebound,report(image,changed,cut,8).head()).frozen.get(B::a).length()==1,
      P::accept(s,shortReport).frozen.get(B::a)==[],
      a.ids==serialUnits(rules,parts(left)._2) and b.ids==serialUnits(rules,parts(right)._2),
      ca==2 and cb==3,resident(key,key.with("weights",19),saved,a.ids)==0,
      resident(key,key.with("generation",5),saved,b.ids)==0,resident(key,key,a.ids,a.ids)==a.ids.length()-1,
      work==[(B::a,2,172),(B::b,3,120),(B::b,4,55),(B::a,3,55)],
      sameState(ra,reference(a.ids),a.ids.length()) and sameState(rb,reference(b.ids),b.ids.length()),
      not(sameState(corrupt,reference(a.ids),a.ids.length())),
      B::adoptBoth(B::acknowledge(dec,7,8)).rows.get(B::b).pieces==1,
    })
  }
  pure def costs(n:int,z:int): (int,int,int,int) = {
    val stem=range(0,z).foldl([], (s,_)=>s.append(122)).concat([97,98])
    val k=capture(image,stem)
    range(0,n).foldl((0,k.s.visits,0,k.s.visits),(tot,i)=>{
      val suffix=range(0,i).foldl([99],(w,_)=>w.append(120))
      (tot._1+fresh(image,stem.concat(suffix),true).visits,tot._2+feed(rules,k.s.held,suffix,true).visits,
       tot._3+native(rules,stem.concat(suffix))._2,tot._4)
    })
  }
  run rankCostTest = {
    val eight=costs(8,16)
    val two=costs(2,0)
    assert(and {
      eight==(1016,323,492,99) and eight._1-eight._2==7*eight._4,
      two==(26,23,9,3),two._2+3==two._1,
      // Complete repeated chunks have a stronger alternative: one reference
      // result serves all subscribers. The open-prefix route also pays setup.
      native(rules,[97,98,99])._2<fresh(image,[97,98,99],true).visits,
    })
  }

  // With eight positive, simultaneous, non-preemptive jobs on seven idle
  // workers, moving jobs from a collision to an idle lane cannot increase
  // makespan. An optimum has exactly one pair. Enumerate all 28 pairs.
  pure def bestSeven(jobs:List[int]): int = {
    val peak=jobs.foldl(0,(m,t)=>if (t>m) t else m)
    val sum=jobs.foldl(0,(n,t)=>n+t)
    jobs.indices().fold(sum,(best,i)=>jobs.indices().fold(best,(b,j)=>{
      val pair=jobs[i]+jobs[j]
      val end=if (pair>peak) pair else peak
      if (i<j and end<b) end else b
    }))
  }
  run rankServiceTest = {
    val stem=range(0,9).foldl([], (s,_)=>s.concat([97,98]))
    val k=capture(image,stem)
    val tails=0.to(7).mapBy(i=>range(0,i).foldl([99],(s,_)=>s.append(120)))
    val lengths=range(0,8).foldl((List(),List(),0),(s,i)=>{
      val suffix=tails.get(i)
      val bytes=stem.concat(suffix)
      (s._1.append(fresh(image,bytes,true).visits),s._2.append(feed(rules,k.s.held,suffix,true).visits),
        s._3+native(rules,bytes)._2)
    })
    val dup=stem.concat(tails.get(0))
    assert(and {
      0.to(7).map(i=>stem.concat(tails.get(i))).size()==8,
      0.to(7).forall(i=>fromCut(k,tails.get(i))==native(rules,stem.concat(tails.get(i)))._1),
      k.s.ids==[173,173,173,173] and k.s.visits==59,
      lengths._1==[66,72,78,84,90,96,102,108] and lengths._2==[7,13,19,25,31,37,43,49],
      lengths._1.foldl(0,(n,x)=>n+x)==696 and lengths._2.foldl(k.s.visits,(n,x)=>n+x)==283,
      lengths._3==1740 and bestSeven(lengths._1)==138 and k.s.visits+bestSeven(lengths._2)==108,
      // With eight copies of exactly the same chunk one completed native
      // encode costs 165 pair probes, and every subscriber can use its IDs.
      native(rules,dup)._2==165 and fromCut(k,tails.get(0))==native(rules,dup)._1,
    })
  }

  run rankNativeRestartTest = {
    val words=0.to(5).fold(Set(),(seen,n)=>seen.union(powers(Set(97,98,99),n)))
    val stem=range(0,9).foldl([], (s,_)=>s.concat([97,98]))
    val k=capture(image,stem)
    val p=prepare(k,2)
    val lens=range(0,8).foldl([], (s,i)=>{
      val suffix=range(0,i).foldl([99],(w,_)=>w.append(120))
      s.append(native(rules,p.seed.head().concat(suffix))._2)
    })
    val privateLens=range(0,8).foldl([], (s,i)=>{
      val suffix=range(0,i).foldl([99],(w,_)=>w.append(120))
      s.append(native(rules,stem.concat(suffix))._2)
    })
    val prepVisits=range(0,3).foldl(k.s.visits,(v,n)=>v+capture(image,stem.slice(stem.length()-n,stem.length())).s.visits)
    val s=P::start(F::regular,image.policy,left,right)
    val a=preparedReport(image,s.jobs.get(B::a),prepare(cut,2),8).head()
    val b=preparedReport(image,s.jobs.get(B::b),prepare(cut,2),8).head()
    assert(and {
      p.seed==[[97,98]] and prepare(cut,2).seed==[[97,98]] and prepare(k,1).seed==[] and prepare(capture(image,[122]),0).seed==[[]],
      // Empty output alone admits the empty seed and loses the pending ab.
      capture(image,[]).s.ids==[] and k.s.ids.concat(native(rules,[99])._1)!=resume(p,[99]),
      words.forall(w=>0.to(w.length()).forall(n=>{
        val prefix=capture(image,w.slice(0,n))
        resume(prepare(prefix,2),w.slice(n,w.length()))==native(rules,w)._1
      })),
      a.ids==[122,122,172,55] and b.ids==[122,122,171,120,55] and P::accept(P::accept(s,a),b).frozen.get(B::b)==[b],
      lens==[3,6,9,12,15,18,21,24] and lens.foldl(0,(total,t)=>total+t)==108 and bestSeven(lens)==24,
      prepVisits==63 and privateLens.foldl(0,(total,t)=>total+t)==1740 and bestSeven(privateLens)==345,
    })
  }

  // The family owns one immutable producer scope. Each subscriber retains
  // its own actor wait. The single-slot notification ring starts full.
  type Family={gen:int,worker:bool,latched:List[Cut],waiting:Set[P::Job],ring:N::Ring,rows:P::S}
  pure val family: Family = {
    val rows=P::start(F::regular,image.policy,left,right)
    {gen:4,worker:true,latched:[],waiting:B::both.map(i=>rows.jobs.get(i)),
     ring:N::publish(N::reserve(N::empty,N::ka),N::ka),rows:rows}
  }
  pure def latch(f:Family,gen:int): Family =
    if (gen!=f.gen or not(f.worker) or f.latched!=[]) f else
      {...f,latched:[capture(image,common)],ring:N::reserve(f.ring,N::kb)}
  pure def joined(f:Family,gen:int): Family =
    if (gen==f.gen and f.latched!=[]) f.with("worker",false) else f
  pure def dropA(f:Family): Family = {
    val s=f.rows
    {...f,waiting:f.waiting.exclude(Set(s.jobs.get(B::a))),
      rows:s.with("batch",B::updateRow(s.batch,B::a,B::stopCut(s.batch.rows.get(B::a))))}
  }
  pure def ownerTurn(f:Family,id:int,turn:int): Family = {
    val j=f.rows.jobs.get(id)
    if (turn%8!=2 or not(f.waiting.contains(j)) or f.latched==[]) f else
      {...f,rows:P::accept(f.rows,report(image,j,f.latched.head(),8).head()),waiting:f.waiting.exclude(Set(j))}
  }
  run rankActorTest = {
    val s=family
    val published=latch(s,4)
    val x=dropA(published)
    val y=latch(dropA(s),4)
    val done=ownerTurn(joined(x,4),B::b,10)
    // The unconsumed hint belongs to A throughout. Missing the turn at 2
    // permits service at 10 only with a reserved recurring owner visit.
    val old=report(image,s.rows.jobs.get(B::a),cut,8).head()
    assert(and {
      N::full(s.ring) and published.ring==s.ring and published.worker,
      x==y and x.latched==[cut] and latch(x,4)==x and latch(s,3)==s and joined(x,3)==x,
      ownerTurn(s,B::b,2)==s and ownerTurn(x,B::b,9)==x and ownerTurn(x,B::a,10)==x,
      done==joined(dropA(ownerTurn(published,B::b,10)),4) and not(done.worker) and done.waiting==Set(),
      done.rows.frozen.get(B::b)==report(image,s.rows.jobs.get(B::b),cut,8) and done.ring==s.ring,
      P::accept(done.rows,old)==done.rows and ownerTurn(done,B::b,18)==done,
    })
  }
}
