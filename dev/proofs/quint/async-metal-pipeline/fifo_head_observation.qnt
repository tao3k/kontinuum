// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
module fifo_head_observation {
  import structured_row as R from "./structured_row"
  import mixed_result as M from "./mixed_result"
  import causal_chunk as C from "./causal_chunk"
  import structured_batch as B from "./structured_batch"
  import token_piece_wave as T from "./token_piece_wave"

  // Each status is read on the original command object. Visibility
  // includes the original host buffer, generation and required coherency.
  type Key={ticket:(int,int,int),lease:int}
  type Reply=Failed | Values(List[int])
  type Physical=Running | DeviceError | Completed(List[int])
  type Sample={origin:Key,status:Physical,visible:bool}
  type Entry={key:Key,owner:M::Wait,saved:List[Reply]}
  type Session={model:M::World,entries:List[Entry],released:List[Key]}
  type Policy=Callbacks | Head | Both
  pure def lease(c:B::Command): Key = {ticket:B::commandKey(c),lease:100+c.epoch}
  pure def collect(e:Entry,s:Sample): Entry =
    if (e.key!=s.origin or e.saved!=[]) e else match s.status {
      | Running => e
      | DeviceError => e.with("saved",[Failed])
      | Completed(words) => if (s.visible) e.with("saved",[Values(words)]) else e
    }
  pure def notice(w:Session,s:Sample): Session = w.with("entries",
    w.entries.foldl([],(acc,e)=>acc.append(collect(e,s))))
  pure def visit(w:Session,statuses:List[Sample],mode:Policy): (Session,int) = {
    val xs=w.entries
    val scan=range(0,xs.length()).foldl(([],0),(acc,i)=>{
      val e=xs[i]
      if (e.saved!=[] or mode==Callbacks or (mode==Head and i!=0)) (acc._1.append(e),acc._2)
      else {
        // An immutable read snapshot can be delivered across slot reuse.
        val records=statuses.select(s=>s.origin.ticket._2==e.key.ticket._2)
        val got=if (records.length()==1) collect(e,records.head()) else e
        (acc._1.append(got),acc._2+1)
      }
    })
    (w.with("entries",scan._1),scan._2)
  }
  pure def values(r:Reply): List[int] = match r { Failed => [] | Values(words) => words }
  pure def reap(w:Session): Session = {
    val b=w.model.stream.batch
    if (b.fifo==[] or w.entries==[]) w else {
      val c=b.fifo.head()
      val e=w.entries.head()
      if (e.key!=lease(c) or e.saved==[] or c.work!=B::Ordinary or c.signaled) w else {
        val words=values(e.saved.head())
        val ok=words.length()==1
        val ord=B::retireWithReceipt(B::returnPayload(b,B::commandKey(c),if (c.prefill) [] else words)).head()._2
        val row=ord.rows.get(B::a)
        val current=e.owner==w.model.current and e.owner.row==B::binding(row,B::a) and
          R::samePlan(row.ctx,ord.activePlan)
        val badA=c.prefill and current and not(ok)
        val batch=if (badA) B::updateRow(ord,B::a,B::stopCut(row)) else
          if (not(c.prefill) and not(ok) and B::binding(ord.rows.get(B::b),B::b)==c.packed.head().key)
          B::updateRow(ord,B::b,B::stopCut(ord.rows.get(B::b))) else ord
        val extent=if (c.prefill and current and ok)
          [{owner:e.owner,extent:e.owner.start+3,tail:words}] else w.model.pending
        val m={...w.model,stream:w.model.stream.with("batch",batch),pending:extent}
        {model:m,entries:w.entries.tail(),released:w.released.append(e.key)}
      }
    }
  }

  // The tool adapter has produced the three frozen input rows. A retains
  // its old committed root and its parked writer during this append.
  pure val split: (Session,List[Sample]) = {
    val base=M::initial
    val old=base.stream.batch
    val tool=B::updateRow(old,B::a,old.rows.get(B::a).with("prefixState",B::Encoded))
    val a=B::issuePackedAt(tool,[B::a],true,0)
    val both=B::issuePackedAt(T::prepare(a,Set(B::b)),[B::b],false,1)
    val inputs=M::inputs(3)
    val as=M::layers(inputs.slice(1,4),Set(2),base.kv)
    val bs=M::layers([inputs[0]],Set(0),as.mem)
    val token=M::sampled(bs.out[0].h,both.fifo[1].packed[0])
    val entries=both.fifo.foldl([],(acc,c)=>acc.append({key:lease(c),owner:base.current,saved:[]}))
    val s={model:{...base,kv:bs.mem,stream:base.stream.with("batch",both)},entries:entries,released:[]}
    (s,[{origin:entries[0].key,status:Completed([as.out[0].h]),visible:true},
        {origin:entries[1].key,status:Completed([token]),visible:true}])
  }
  // Use the adopted B token and the page image written by the split. Hold
  // the new ticket open so an old callback can race the reused slot.
  pure def nextPeer(w:Session): (Session,Sample) = {
    val m=M::takeB(w.model)
    val b=m.stream.batch
    val row=b.rows.get(B::b)
    val input={cell:C::cell(row.ctx.root,m.endB),h:M::embed(row.staging.head().value)}
    val physical=M::layers([input],Set(0),m.kv)
    val flight=B::issuePackedAt(T::prepare(b,Set(B::b)),[B::b],false,0)
    val c=flight.fifo.head()
    val t=M::sampled(physical.out[0].h,c.packed.head())
    val e={key:lease(c),owner:m.current,saved:[]}
    ({...w,model:{...m,kv:physical.mem,stream:m.stream.with("batch",flight)},entries:[e]},
      {origin:e.key,status:Completed([t]),visible:true})
  }
  run fifoToolTest = {
    val (s,p)=split
    val (a,b)=(p[0],p[1])
    val known=notice(s,b)
    val waiting=reap(visit(known,p,Callbacks)._1)
    val first=visit(known,p,Head)
    val retireA=reap(first._1)
    val second=visit(retireA,p,Head)
    val retired=reap(second._1)
    val baseline=reap(reap(notice(known,a)))
    val (younger,newResult)=nextPeer(retired)
    val late=notice(younger,a)
    val wrong=newResult.with("origin",newResult.origin.with("lease",a.origin.lease))
    val ready=reap(visit(late,[newResult],Head)._1)
    val framed=M::attachB(M::takeB(ready.model))
    val done=framed.with("stream",T::flush(framed.stream,B::b))
    val adopted=M::adoptA(done)
    val ref=C::serial(M::inputs(3).append({cell:C::cell(52,22),h:M::embed(193)}))
    assert(and {
      s.entries.length()==2 and s.model.stream.batch.fifo[0].prefill and not(s.model.stream.batch.fifo[1].prefill),
      waiting==known and first._2==1 and second._2==0 and retired==baseline,
      retired.released==[a.origin,b.origin] and retired.model.endA==12 and retired.model.kept==[],
      newResult.origin.ticket._2==a.origin.ticket._2 and newResult.origin!=a.origin,
      late==younger and notice(younger,wrong)==younger and reap(visit(younger,[a],Head)._1)==younger,
      ready.released==[a.origin,b.origin,newResult.origin] and notice(ready,b)==ready,
      adopted.endA==15 and adopted.kept==[ref.out[3].h] and adopted.endB==23 and
        done.stream.writers.get(B::a)==M::initial.stream.writers.get(B::a) and
        done.stream.writers.get(B::b).accepted==[100,97,116,97,58,32,44,49,50,93,10,10],
      Set(41,52).forall(root=>range(0,if (root==41) 15 else 23).indices().forall(pos=>
        Set(0,1).forall(l=>{
          val cell=C::cell(root,pos)
          adopted.kv.get(C::addr(C::table,l,cell))==ref.mem.get(C::key(l,cell))
        }))),
    })
  }

  run fifoEvidenceTest = {
    val (s,p)=split
    val a=p[0]
    val b=p[1]
    val idle=s.model.stream.batch
    val running=a.with("status",Running)
    val privateBytes=a.with("visible",false)
    val err=a.with("status",DeviceError).with("visible",false)
    val young=notice(s,b)
    val failed=reap(visit(young,[err,b],Head)._1)
    val done=reap(failed)
    val peer=M::nextB(M::takeB(done.model))
    val badB=reap(reap(visit(s,[a,b.with("status",DeviceError)],Both)._1))
    val bothFailed=reap(reap(visit(s,[err,b.with("status",DeviceError)],Both)._1))
    val malformed=reap(notice(s,a.with("status",Completed([]))))
    val stale=a.with("origin",a.origin.with("ticket",(99,0,a.origin.ticket._3)))
    val cancelled=s.with("model",s.model.with("permitA",false))
    val denied=M::adoptA(reap(reap(visit(cancelled,p,Both)._1)).model)
    assert(and {
      reap(visit(young,[running,b],Head)._1)==young and reap(visit(young,[privateBytes,b],Head)._1)==young,
      reap(visit(young,[stale,b],Head)._1)==young and notice(young,stale)==young,
      done.model.pending==[] and done.model.endA==12 and done.model.stream.batch.rows.get(B::a).phase==B::RowError and
        done.model.stream.batch.rows.get(B::b).phase==B::Review and done.released==[a.origin,b.origin],
      peer.stream.batch.rows.get(B::b).sent==4 and peer.stream.writers.get(B::b).accepted==
        [100,97,116,97,58,32,44,49,50,93,10,10],
      bothFailed.model.stream.batch.rows.get(B::b).phase==B::RowError and
        bothFailed.model.stream.batch.rows.get(B::b).sent==idle.rows.get(B::b).sent and
        bothFailed.model.pending==[] and malformed.model.pending==[] and malformed.released==[a.origin],
      badB.model.stream.batch.rows.get(B::b).phase==B::RowError and badB.model.stream.batch.rows.get(B::b).sent==idle.rows.get(B::b).sent,
      denied.endA==12 and denied.kept==[] and not(denied.permitA),
    })
  }

  type Rounds={pending:List[int],cached:Set[int],retired:List[(int,int)],reads:int,peak:int}
  pure def runFences(a:int,b:int,ca:int,cb:int,start:int,mode:Policy,booked:bool): Rounds =
    range(0,7).foldl({pending:[0,1],cached:Set(),retired:[],reads:0,peak:0},(s,i)=>{
      val notified=s.pending.indices().map(j=>s.pending[j]).filter(k=>i>=(if (k==0) ca else cb))
      val known=s.cached.union(notified)
      val asked=if (mode==Callbacks or i<start) Set() else s.pending.indices().filter(j=>
        (mode==Both or j==0) and (not(booked) or i==start+s.pending[j]) and
        not(known.contains(s.pending[j]))).map(j=>s.pending[j])
      val available=known.union(asked.filter(k=>i>=(if (k==0) a else b)))
      val take=s.pending!=[] and available.contains(s.pending.head())
      {pending:if (take) s.pending.tail() else s.pending,cached:available,
        retired:if (take) s.retired.append((i,s.pending.head())) else s.retired,
        reads:s.reads+asked.size(),peak:if (asked.size()>s.peak) asked.size() else s.peak}
    })
  pure def runVisits(a:int,b:int,ca:int,cb:int,start:int,mode:Policy): Rounds =
    runFences(a,b,ca,cb,start,mode,false)
  run fifoScheduleTest = {
    val omitted=9
    val schedules=tuples(0.to(3),0.to(3),Set(0,2,9),Set(0,2,9),0.to(4))
    val latest=runVisits(1,2,omitted,2,2,Head)
    val clean=runVisits(1,2,1,2,2,Head)
    assert(and {
      schedules.forall(x=>{
        val (a,b,da,db,start)=x
        val h=runVisits(a,b,a+da,b+db,start,Head)
        val e=runVisits(a,b,a+da,b+db,start,Both)
        h.retired==e.retired and h.pending==e.pending and h.peak<=1 and h.reads<=e.reads
      }),
      latest.retired==[(2,0),(3,1)] and latest.reads==1 and clean.reads==0,
      runVisits(1,2,omitted,omitted,2,Callbacks).retired==[] and
        runVisits(1,2,omitted,omitted,2,Head).retired==[(2,0),(3,1)] and
        runVisits(1,2,omitted,omitted,3,Head).retired==[(3,0),(4,1)],
      runVisits(1,2,omitted,omitted,0,Both).peak==2,
    })
  }
  run fifoBookingTest = {
    val admitted=tuples(0.to(2),0.to(3),Set(0,2,9),Set(0,2,9))
    val quiet=runFences(1,2,9,9,2,Head,true)
    val timely=runFences(1,2,1,2,2,Head,true)
    val one=runFences(0,3,0,9,2,Head,true)
    assert(and {
      admitted.forall(x=>{
        val (a,b,da,db)=x
        val f=runFences(a,b,a+da,b+db,2,Head,true)
        val scan=runVisits(a,b,a+da,b+db,2,Head)
        f.retired.length()==2 and f.retired[1]._1<=3 and f.peak<=1 and f.reads<=2 and f.reads<=scan.reads
      }),
      quiet.retired==[(2,0),(3,1)] and quiet.reads==2 and timely.reads==0,
      one.retired==[(0,0),(3,1)] and one.reads==1 and runVisits(0,3,0,9,2,Head).reads==2,
      runVisits(0,1,9,9,0,Head).retired==[(0,0),(1,1)] and
        runFences(0,1,9,9,2,Head,true).retired==[(2,0),(3,1)],
      runFences(3,2,9,9,2,Head,true).pending==[0,1],
    })
  }
}
