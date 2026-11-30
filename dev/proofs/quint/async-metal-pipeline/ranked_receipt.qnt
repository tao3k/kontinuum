// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
module ranked_receipt {
  // A nonnegative key orders two checked scores, smaller original ID
  // breaks a tie. A negative key classifies a NaN at an eligible ID.
  pure def dictionary(ds:List[int]): Set[int] = ds.foldl(Set(),(s,t)=>s.union(Set(t)))
  pure def states(n:int): int = range(0,n).foldl(1,(c,i)=>1+(i+1)*c)
  pure def order(ds:List[int],strength:int->int): List[int] =
    ds.foldl([],(rs,t)=>if (strength.get(t)<0) rs else {
      pure def before(v:int): bool = strength.get(v)>strength.get(t) or (strength.get(v)==strength.get(t) and v<t)
      rs.select(before).append(t).concat(rs.select(v=>not(before(v))))
    })
  pure def pack(ds:List[int],rs:List[int]): int =
    rs.foldl({remaining:ds,scale:1,code:0},(s,t)=>{
      val i=s.remaining.indices().filter(j=>s.remaining[j]==t).getOnlyElement()
      {remaining:s.remaining.select(v=>v!=t),scale:s.scale*s.remaining.length(),
       code:s.code+s.scale*(1+i)}
    }).code
  pure def read(ds:List[int],code:int): List[int] = {
    val out=ds.foldl({remaining:ds,rest:code,ordered:[]},(s,unused)=>if (s.rest<=0) s else {
      val t=s.remaining[(s.rest-1)%s.remaining.length()]
      {remaining:s.remaining.select(v=>v!=t),rest:(s.rest-1)/s.remaining.length(),ordered:s.ordered.append(t)}
    })
    out.ordered
  }
  pure def legal(ds:List[int]): bool = ds.length()<=12 and dictionary(ds).size()==ds.length() and
    dictionary(ds).forall(t=>t>=0)
  pure def selectWord(ds:List[int],code:int,fresh:Set[int]): List[int] =
    if (not(legal(ds)) or code<0 or code>=states(ds.length()) or not(fresh.subseteq(dictionary(ds)))) []
    else {
      val rs=read(ds,code)
      if (fresh==Set()) [-1] else if (not(fresh.subseteq(dictionary(rs)))) [-2]
      else [rs.select(t=>fresh.contains(t)).head()]
    }

  type Kind = TokenId | RankedSubset
  type Origin={kind:Kind,rows:int,queue:int,slot:int,epoch:int,ordinal:int,binary:int,cut:int,domain:int,width:int,ids:List[int]}
  type Cell={source:Origin,word:List[int],pinned:bool,failed:bool}
  pure def admit(o:Origin,upper:Set[int],peak:int,base:int,src:int,scratch:int,cap:int): List[Cell] =
    if (o.kind!=RankedSubset or o.ordinal<0 or o.ordinal>=o.rows or not(legal(o.ids)) or
        o.width<=0 or o.width>2^31 or dictionary(o.ids).exists(t=>t>=o.width) or not(upper.subseteq(dictionary(o.ids))) or
        Set(peak,base,src,scratch,cap).exists(n=>n<0) or
        base+src+scratch+1>cap or base+1+peak>cap) []
    else [{source:o,word:[],pinned:true,failed:false}]
  // Only the original retirement owns the pins. An authenticated error
  // becomes a durable failure for the owner and frees the original borrow.
  pure def retire(s:Cell,actual:Origin,words:List[int],success:bool): Cell =
    if (not(s.pinned) or actual!=s.source) s else {
      val drained=s.with("pinned",false)
      if (not(success) or words.length()!=actual.rows) drained.with("failed",true) else {
        val code=words[actual.ordinal]
        if (code<0 or code>=states(actual.ids.length())) drained.with("failed",true)
        else drained.with("word",[code])
      }
    }
  pure def consume(s:Cell,expected:Origin,mask:Set[int],sameValue:bool,currentWait:bool,credit:bool): List[int] =
    if (s.word==[] or s.source!=expected or not(sameValue and currentWait and credit)) []
    else selectWord(expected.ids,s.word.head(),mask)

  pure val ids=[193,1,66]
  pure val o={kind:RankedSubset,rows:2,queue:3,slot:0,epoch:7,ordinal:1,binary:31,cut:92,domain:8,width:256,ids:ids}
  run rankedImageTest = {
    val m=dictionary(ids)
    val ks=Set(-1,0,1,2)
    val images=tuples(ks,ks,ks).map(p=>Map(193->p._1,1->p._2,66->p._3))
    pure def oracle(values:int->int,mask:Set[int]): int = if (mask.exists(t=>values.get(t)<0)) -2 else
      mask.fold(-1,(a,t)=>if (a<0 or values.get(t)>values.get(a) or (values.get(a)==values.get(t) and t<a)) t else a)
    val queries=m.powerset()
    val observations=images.map(v=>queries.mapBy(q=>oracle(v,q)))
    assert(and {
      observations.size()==16 and images.map(v=>pack(ids,order(ids,v)))==0.to(15),
      images.forall(v=>queries.forall(q=>selectWord(ids,pack(ids,order(ids,v)),q)==[oracle(v,q)])),
      states(12)==1302061345 and states(13)>2^31 and not(legal(range(0,13))),
      selectWord(ids,16,m)==[] and selectWord(ids,0,Set(90))==[] and selectWord([1,1],1,Set(1))==[],
    })
  }
  run rankedTransferTest = {
    val prepared=admit(o,dictionary(ids),10,12,4,2,23).head()
    val strength=Map(193->0,1->3,66->2)
    val code=pack(ids,order(ids,strength))
    val ready=retire(prepared,o,[0,code],true)
    val newer=o.with("epoch",8)
    assert(and {
      admit(o.with("kind",TokenId),Set(1),10,12,4,2,23)==[] and
        admit(o.with("width",193),Set(1),10,12,4,2,23)==[] and
        retire(prepared,o,[0,code],false)=={...prepared,pinned:false,failed:true} and
        admit(o,Set(3),10,12,4,2,23)==[] and admit(o,Set(1),10,12,4,2,22)==[] and
        admit(o,Set(1),1,12,8,3,23)==[],
      retire(prepared,newer,[0,code],true)==prepared and retire(prepared,o,[code],true)=={...prepared,pinned:false,failed:true} and
        retire(prepared,o,[0,16],true)=={...prepared,pinned:false,failed:true} and retire(ready,newer,[0,0],true)==ready,
      ready.word==[code] and not(ready.pinned) and consume(ready,o,Set(193,66),true,true,true)==[66],
      consume(ready,newer,Set(66),true,true,true)==[] and consume(ready,o.with("ids",[66,193,1]),Set(66),true,true,true)==[] and
        consume(ready,o,Set(66),true,false,true)==[] and consume(ready,o,Set(66),false,true,true)==[] and
        consume(ready,o,Set(66),true,true,false)==[],
    })
  }
}
