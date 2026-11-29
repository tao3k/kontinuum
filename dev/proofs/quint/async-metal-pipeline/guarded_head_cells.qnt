// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
module guarded_head_cells {
  import shared_syntax_mask as S from "./shared_syntax_mask"
  import greedy_score_return as G from "./greedy_score_return"
  import structured_batch as B from "./structured_batch"
  import structured_row as R from "./structured_row"
  import head_routes as H from "./head_routes"
  import token_piece_wave as T from "./token_piece_wave"

  type Parts={left:List[int],right:List[int]}
  pure def members(xs:List[int]): Set[int] = xs.indices().map(i=>xs[i])
  pure def count(n:int,m:int): int = 1+n+m+2*n*m
  pure def valid(p:Parts): bool = {
    val a=members(p.left)
    val b=members(p.right)
    p.left.length()>0 and p.right.length()>0 and a.size()==p.left.length() and
      b.size()==p.right.length() and a.intersect(b)==Set() and count(a.size(),b.size())<=G::sign
  }
  pure def top(ids:List[int],width:int,w:int=>int): int = {
    val support=members(ids)
    ids.foldl(0,(k,t)=>G::imax(k,G::leaf(width,support,t,w(t))))
  }
  pure def capture(p:Parts,width:int,w:int=>int): List[int] = {
    val l=top(p.left,width,w)
    val r=top(p.right,width,w)
    val a=p.left.indices().fold(-1,(found,i)=>if (p.left[i]==G::wire(l)) i else found)
    val b=p.right.indices().fold(-1,(found,i)=>if (p.right[i]==G::wire(r)) i else found)
    val n=p.left.length()
    val m=p.right.length()
    if (not(valid(p)) or width<=0 or width>G::sign or
      members(p.left.concat(p.right)).exists(t=>t<0 or t>=width)) []
    else [if (l==G::bad and r==G::bad) 0 else if (r==G::bad) 1+a
      else if (l==G::bad) 1+n+b else 1+n+m+(if (l>r) n*m else 0)+m*a+b]
  }
  pure def lookup(p:Parts,word:int,l:bool,r:bool): List[int] = {
    val n=p.left.length()
    val m=p.right.length()
    if (not(valid(p)) or word<0 or word>=count(n,m)) [] else if (not(l or r)) [-1]
    else if (word==0) [-2]
    else if (word<=n) [if (r) -2 else p.left[word-1]]
    else if (word<=n+m) [if (l) -2 else p.right[word-1-n]]
    else {
      val d=word-1-n-m
      val leftFirst=d>=n*m
      val pair=d%(n*m)
      [if (l and (not(r) or leftFirst)) p.left[pair/m] else p.right[pair%m]]
    }
  }
  pure def support(p:Parts,l:bool,r:bool): Set[int] =
    (if (l) members(p.left) else Set()).union(if (r) members(p.right) else Set())

  // The fixture's admitted terminal rule is total on the parser table.
  // ID 66 is the independent fact guard, including when its spelling
  // aliases ID 1. Other terminals use the always-enabled guard.
  type Cut={key:R::Key,operand:int,rule:int}
  type Frozen={cut:Cut,view:S::View,parts:Parts}
  pure def compile(c:Cut): List[Frozen] = {
    val v=S::view(c.key)
    val tbl=S::table(v)
    val sorted=range(0,c.key.ctx.domain.rows).select(t=>tbl.post.keys().contains(t))
    val parts={left:sorted.select(t=>t!=66),right:sorted.select(t=>t==66)}
    if (c.rule!=1 or not(c.key.ctx.checkedScores) or not(valid(parts))) []
    else [{cut:c,view:v,parts:parts}]
  }
  pure def resume(f:Frozen,current:Cut,ownerWait:R::Key,credit:bool,word:int): List[int] = {
    val x=f.cut.key
    val y=current.key
    if (ownerWait!=y or not(credit) or f.cut.rule!=current.rule or f.view!=S::view(y) or
      not(R::samePlan(x.ctx,y.ctx)) or x.ctx.order!=y.ctx.order or
      f.cut.operand!=current.operand or x.ctx.root!=y.ctx.root) []
    else lookup(f.parts,word,true,y.ctx.facts!=6)
  }

  // This pilot offers one format for the checked parent executable in the
  // fixture. Packed rows enter with both complete groups already projected.
  // operand interns the full read identity within this loaded plan.
  type Binding={source:R::Origin,frozen:Frozen,parent:int,binary:int}
  type Saved={binding:Binding,word:int}
  type Subscription={source:Binding,wait:R::Key}
  pure def resumeSaved(cell:Saved,subscription:Subscription,current:Cut,owner:B::S): List[int] = {
    val id=current.key.row
    val row=owner.rows.get(id)
    if (cell.binding!=subscription.source or subscription.wait!=current.key or not(R::samePlan(row.ctx,owner.activePlan)) or
      row.phase!=B::Masking or row.prefixState!=B::Resident) []
    else resume(subscription.source.frozen,current,B::binding(row,id),row.held,cell.word)
  }
  pure def issueBindings(c:B::Command,operands:List[int],binary:int): List[Binding] =
    if (c.prefill or c.entry==[] or binary!=232 or c.entry.head().binary!=132 or
      not(H::checkedGreedy(c.entry.head().kind)) or operands.length()!=c.packed.length()) [] else
    range(0,c.packed.length()).foldl([],(acc,i)=>{
      val m=c.packed[i]
      val fs=compile({key:m.key,operand:operands[i],rule:1})
      if (fs==[]) acc else {
        val f=fs.head()
        if (members(f.parts.left.concat(f.parts.right))!=m.allowed) acc
        else acc.append({source:R::sourceAt(B::commandKey(c),i,m.key),frozen:f,parent:c.entry.head().binary,binary:binary})
      }
    })
  pure def land(s:B::S,bound:List[Binding],operands:List[int],success:bool): List[(B::S,List[Saved])] =
    if (s.fifo==[]) [] else {
      val c=s.fifo.head()
      if (not(c.signaled) or bound==[] or bound.length()!=c.packed.length() or
        bound!=issueBindings(c,operands,232)) [] else {
        val shape=success and c.outputs.length()==bound.length()
        val cells=bound.foldl([],(acc,b)=>{
          val i=b.source.ordinal
          if (not(shape)) acc else {
            val word=c.outputs[i]
            if (lookup(b.frozen.parts,word,true,true)==[]) acc
            else acc.append({binding:b,word:word})
          }
        })
        val decoded=bound.foldl([],(acc,b)=>{
          val row=cells.select(cell=>cell.binding==b)
          acc.append(if (row==[]) -3 else lookup(b.frozen.parts,row.head().word,true,true).head())
        })
        val ordinary=s.with("fifo",[c.with("outputs",decoded)].concat(s.fifo.tail()))
        [(B::retireWithReceipt(ordinary).head()._2,cells)]
      }
    }

  run guardBatchTest = {
    val s=G::submit(G::start,[B::b,B::a])
    val c=s.fifo.head()
    val values=[70,71]
    val bound=issueBindings(c,values,232)
    val raw=bound.foldl([],(acc,b)=>acc.append(capture(b.frozen.parts,256,
      t=>G::words(b.source.key,t)).head()))
    val signaled=B::returnPayload(s,B::commandKey(c),raw)
    val good=land(signaled,bound,values,true).head()
    val broken=land(B::returnPayload(s,B::commandKey(c),[raw[0],999]),bound,values,true).head()
    val failed=land(signaled,bound,values,false).head()
    val actual=T::take(T::take(good._1,B::a),B::b)
    val reference=T::take(T::take(G::returned(s),B::a),B::b)
    val old=bound.foldl([],(xs,b)=>xs.append(b.with("source",R::shiftOrigin(b.source))))
    val wrong=bound.foldl([],(xs,b)=>xs.append(b.with("source",b.source.with("ticket",(c.instance,c.slot,c.epoch+1)))))
    val bKey=bound[0].source.key
    val narrowed=bKey.with("ctx",bKey.ctx.with("facts",6))
    val restored=bound[0].frozen.cut.with("key",narrowed)
    val owner=B::startGrantedMask(B::updateRow(G::start,B::b,G::start.rows.get(B::b).with("ctx",narrowed.ctx)),B::b,true)
    val live=owner.rows.get(B::b)
    val sub={source:bound[0],wait:narrowed}
    val retry=narrowed.with("attempt",narrowed.attempt+1)
    val reborn=narrowed.with("ctx",narrowed.ctx.with("incarnation",narrowed.ctx.incarnation+1))
    val newOwner=B::updateRow(owner,B::b,live.with("ctx",reborn.ctx))
    assert(and {
      bound.length()==2 and good._2.length()==2 and actual==reference,
      good._2[1].binding.source.ordinal==1 and good._2[1].word==raw[1] and raw[0]!=raw[1],
      resumeSaved(good._2[0],sub,restored,owner)==[193] and
        resumeSaved(good._2[0],sub.with("source",wrong[0]),restored,owner)==[],
      resumeSaved(good._2[0],sub,restored,B::updateRow(owner,B::b,live.with("prefixState",B::Unknown)))==[] and
        resumeSaved(good._2[0],sub,restored,B::updateRow(owner,B::b,live.with("held",false)))==[] and
        resumeSaved(good._2[0],sub,restored,B::updateRow(owner,B::b,B::stopCut(live)))==[],
      resumeSaved(good._2[0],sub,restored.with("key",retry),B::updateRow(owner,B::b,live.with("attempt",retry.attempt)))==[],
      resumeSaved(good._2[0],sub,restored.with("key",reborn),newOwner)==[] and
        resumeSaved(good._2[0],sub.with("wait",reborn),restored.with("key",reborn),newOwner)==[193],
      land(s,bound,values,true)==[] and land(good._1,bound,values,true)==[],
      land(signaled,wrong,values,true)==[] and land(signaled,old,values,true)==[],
      land(signaled,bound,[71,70],true)==[] and issueBindings(c,values,231)==[],
      broken._2.length()==1 and broken._1.rows.get(B::a).phase==B::RowError and
        broken._1.rows.get(B::b).phase==B::Review,
      failed._2==[] and failed._1.fifo==[] and failed._1.rows.get(B::b).phase==B::RowError,
    })
  }
  run guardCutTest = {
    val k=S::original(G::start,B::b)
    val origin={key:k,operand:71,rule:1}
    val f=compile(origin).head()
    val late=k.with("ctx",k.ctx.with("facts",6))
    val parked=origin.with("key",late)
    pure def w(t:int): int = if (t==66) G::inf+1 else if (t==1) G::inf else 0
    val raw=capture(f.parts,k.ctx.domain.rows,w).head()
    val changed=k.with("ctx",k.ctx.with("grammar",9))
    val tokenizer=k.with("ctx",k.ctx.with("tokenizer",4))
    val appended=late.with("ctx",late.ctx.with("root",late.ctx.root+1))
    val early=k.with("ctx",k.ctx.with("grammar",8))
    val earlyF=compile(origin.with("key",early)).head()
    val earlyLate=early.with("ctx",early.ctx.with("facts",6))
    pure def oracle(y:R::Key): int =
      G::serial(y.ctx.domain.rows,S::residual(y,S::table(S::view(y))),w,range(0,y.ctx.domain.rows))
    assert(and {
      k.ctx.facts!=6, f.parts=={left:[0,1,193],right:[66]},
      S::spelling(f.view,1)==S::spelling(f.view,66),
      resume(f,origin,k,true,raw)==[oracle(k)] and oracle(k)== -2,
      resume(f,parked,late,true,raw)==[oracle(late)] and oracle(late)==1,
      resume(f,parked,k,true,raw)==[] and resume(f,parked,late,false,raw)==[],
      resume(f,parked.with("operand",72),late,true,raw)==[],
      resume(f,parked.with("key",appended),appended,true,raw)==[],
      resume(f,origin.with("key",changed),changed,true,raw)==[],
      resume(f,origin.with("key",tokenizer),tokenizer,true,raw)==[],
      resume(earlyF,origin.with("key",earlyLate),earlyLate,true,raw)==[],
      resume(f,parked.with("rule",2),late,true,raw)==[] and compile(origin.with("rule",2))==[],
      // A late token-wise predicate can split the left class. It can expose
      // a loser which the captured receipt can never name for this class.
      G::serial(256,Set(0,193),w,[0,1,193])==0 and lookup(f.parts,raw,true,false)==[1],
    })
  }

  run guardWordTest = {
    val p={left:[3,0],right:[2,1]}
    val bits=Set(false,true)
    val masks=tuples(bits,bits)
    val vals=Set(0,G::sign,1,G::inf,G::inf+1)
    val inputs=tuples(vals,vals,vals,vals)
    pure def scores(v:(int,int,int,int)): int->int = Map(0->v._1,1->v._2,2->v._3,3->v._4)
    val outputs=inputs.map(v=>capture(p,4,t=>scores(v).get(t)).head())
    val allQueries=inputs.map(v=>masks.mapBy(x=>G::serial(4,support(p,x._1,x._2),t=>scores(v).get(t),[0,1,2,3])))
    val large={left:range(0,16),right:range(16,32)}
    val wide=capture(large,32,t=>if (t==23) 2 else if (t==14) 1 else 0)
    assert(and {
      inputs.forall(v=>masks.forall(q=>{
        val encoded=capture(p,4,t=>scores(v).get(t)).head()
        lookup(p,encoded,q._1,q._2)==[G::serial(4,support(p,q._1,q._2),t=>scores(v).get(t),[0,1,2,3])]
      })),
      allQueries.size()==13 and outputs==0.to(12),
      count(16,16)==545 and lookup(large,wide.head(),true,true)==[23] and lookup(large,wide.head(),true,false)==[14],
      lookup(large,545,true,true)==[] and capture({left:[1],right:[1]},2,t=>0)==[],
      count(32767,32767)<=G::sign and count(32768,32768)>G::sign,
    })
  }

  // Build concrete binary32 rows that realize every distinguishable return
  // for two groups of sixteen. Positive subnormals 1 and 2 order strictly.
  run guardWideTest = {
    val p={left:range(0,16),right:range(16,32)}
    val possibilities=tuples((-1).to(15),(-1).to(15),Set(false,true)).filter(x=>
      (x._1>=0 and x._2>=0) or not(x._3))
    val seen=possibilities.map(x=>{
      pure def w(t:int): int =
        if ((x._1<0 and t==0) or (x._2<0 and t==16)) G::inf+1
        else if (x._1>=0 and t==x._1) (if (x._3) 2 else 1)
        else if (x._2>=0 and t==16+x._2) (if (x._3) 1 else 2) else 0
      val code=capture(p,32,w).head()
      (code,[lookup(p,code,true,false).head(),lookup(p,code,false,true).head(),lookup(p,code,true,true).head()])
    })
    assert(and {
      possibilities.size()==545 and seen.map(x=>x._1)==0.to(544) and seen.map(x=>x._2).size()==545,
      // If the guard is known first, the exact sparse path can skip 16 physical head rows.
      G::serial(32,members(p.left),t=>if (t>=16) G::inf+1 else 0,p.left)==0,
    })
  }
}
