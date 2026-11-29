// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
module terminal_post {
  import structured_batch as B from "./structured_batch"
  import structured_writer as W from "./structured_writer"
  import stream_renewal as R from "./stream_renewal"

  // Step C has one scheduler producer, one post worker, and a separate
  // event list per request. Each int in the ring tags the destination.
  type Post = { limit:int, ring:List[int], waiting:List[int], worker:List[int], lists:int -> List[int] }
  pure def emptyPost(cap:int): Post =
    {limit:cap,ring:[],waiting:[],worker:[],lists:Map(0->[],1->[],2->[])}
  pure def post(p:Post,id:int): Post =
    if (p.waiting!=[]) p else if (p.ring.length()==p.limit) p.with("waiting",[id])
    else p.with("ring",p.ring.append(id))
  pure def takeHead(p:Post): Post =
    if (p.worker!=[] or p.ring==[]) p else {...p,worker:[p.ring.head()],ring:p.ring.tail()}
  pure def appendEvent(p:Post,id:int): Post = p.with("lists",p.lists.set(id,p.lists.get(id).append(id)))
  pure def deliver(p:Post): Post =
    if (p.worker==[]) p else appendEvent(p,p.worker.head()).with("worker",[])
  pure def resumePut(p:Post): Post =
    if (p.waiting==[] or p.ring.length()>=p.limit) p
    else {...p,ring:p.ring.append(p.waiting.head()),waiting:[]}
  pure def fullPost(cap:int): Post = range(0,cap).foldl(emptyPost(cap),(p,_)=>post(p,2))

  type Kind = DataImage | ReceiptImage | DoneImage
  type Tag = { kind:Kind, op:W::Op }
  type EndRecord = { key:W::Key, meta:List[List[int]] }
  type Cell = { endRecord:List[EndRecord], stage:Kind, image:List[W::Writer], wire:List[int] }
  pure val emptyCell: Cell = {endRecord:[],stage:DataImage,image:[],wire:[]}
  pure val doneBytes = [100,97,116,97,58,32,91,68,79,78,69,93,10,10]
  // A serialized receipt fixture. Production budgets use the qualified
  // serializer's full maximum wire size, independently for each stream.
  pure val receiptBytes = [100,97,116,97,58,32,123,125,10,10]
  type Board = { data:R::State, shared:Post, cells:int -> Cell, reserve:int -> int }
  pure def begin(cap:int): Board = {data:R::start,shared:fullPost(cap),
    cells:Map(B::a->emptyCell,B::b->emptyCell),reserve:Map(B::a->24,B::b->24)}
  pure def setCell(s:Board,id:int,cell:Cell): Board = s.with("cells",s.cells.set(id,cell))
  pure def record(s:Board,id:int,meta:List[List[int]]): EndRecord =
    {key:s.data.writers.get(id).key.with("cutEnd",s.data.cpu.host.batch.rows.get(id).committed),meta:meta}
  // Serialized owner at a final seal. Publishing consumes a pre-admitted
  // private terminal reservation; production must size it before admission.
  pure def publish(s:Board,id:int,endRecord:EndRecord): Board = {
    val cell = s.cells.get(id)
    val n = endRecord.meta.foldl(doneBytes.length(),(total,bs)=>total+bs.length())
    val row = s.data.cpu.host.batch.rows.get(id)
    val w = s.data.writers.get(id)
    val sealed = (row.phase==B::NeedMask or row.phase==B::Prompt) and not(row.held) and
      row.staging==[] and row.result==[] and row.pieces==row.committed
    if (not(sealed) or w.key.branch!=id or w.key.incarnation!=row.ctx.incarnation or
        w.phase==W::Closing or w.phase==W::Abandoned or cell.endRecord!=[] or endRecord!=record(s,id,endRecord.meta) or endRecord.meta.length()>1 or
        n>s.reserve.get(id)) s else setCell(s,id,cell.with("endRecord",[endRecord]))
  }
  pure def fresh(key:W::Key,bytes:List[int]): W::Writer =
    {key:key,bytes:bytes,accepted:[],serial:0,cursor:0,pending:false,phase:W::Open}
  // Only the connection owner can issue the next suffix. The last data
  // flush and terminal publication may occur in either order.
  pure def acquire(s:Board,id:int): Board = {
    val cell = s.cells.get(id)
    if (cell.endRecord==[] or cell.stage!=DataImage) s else {
      val endRecord = cell.endRecord.head()
      val w = s.data.writers.get(id)
      val row = s.data.cpu.host.batch.rows.get(id)
      val virgin = endRecord.key.cutEnd==0 and w.phase==W::Open and w.bytes==[] and
        w.cursor==0 and row.committed==0 and row.outbox==[]
      if ((w.phase!=W::Flushed and not(virgin)) or w.pending or w.key!=endRecord.key or
          w.key.branch!=id or w.key.incarnation!=row.ctx.incarnation or row.sent!=endRecord.key.cutEnd) s
      else if (endRecord.meta==[]) setCell(s,id,{...cell,stage:DoneImage,image:[fresh(w.key,doneBytes)]})
      else setCell(s,id,{...cell,stage:ReceiptImage,image:[fresh(w.key,endRecord.meta.head())]})
    }
  }
  pure def issue(s:Board,id:int): Board = {
    val cell = s.cells.get(id)
    if (cell.image==[]) s else {
      val w = cell.image.head()
      if (w.pending or w.phase!=W::Open) s
      else setCell(s,id,cell.with("image",[{...w,pending:true,serial:w.serial+1}]))
    }
  }
  pure def tag(s:Board,id:int): Tag = {
    val cell = s.cells.get(id)
    {kind:cell.stage,op:W::operation(cell.image.head())}
  }
  pure def settle(s:Board,id:int,t:Tag,reply:W::Reply): Board = {
    val c = s.cells.get(id)
    if (c.image==[] or t.kind!=c.stage) s else {
      val old = c.image.head()
      val w = W::receiveImage(old,t.op,reply)
      if (w==old) s else {
        val bytes = c.wire.concat(w.accepted.slice(old.accepted.length(),w.accepted.length()))
        if (w.phase==W::Flushed and c.stage==ReceiptImage)
          setCell(s,id,{...c,stage:DoneImage,image:[fresh(w.key,doneBytes)],wire:bytes})
        else setCell(s,id,{...c,image:[w],wire:bytes})
      }
    }
  }
  pure def service(s:Board,id:int,r:W::Reply): Board = {
    val pending = issue(s,id)
    settle(pending,id,tag(pending,id),r)
  }
  pure def scanData(s:Board): Board = s.with("data",R::drained(R::flushed(s.data)))
  pure def moreData(s:Board): Board =
    if (s.shared.waiting!=[] or s.cells.get(B::b).endRecord!=[]) s else s.with("data",R::nextPair(s.data))

  run postSourcePressureTest = assert(Set(1,2,4).forall(cap=>{
    val s = begin(cap)
    val base = scanData(s)
    val buffered = appendEvent(s.shared,B::a)
    val blocked = base.with("shared",post(buffered,B::a))
    val popped = takeHead(blocked.shared)
    val resumed = resumePut(popped)
    val live = moreData(blocked.with("shared",resumed))
    and {
      buffered.ring==s.shared.ring,buffered.lists.get(B::a)==[B::a],
      blocked.shared.waiting==[B::a],moreData(blocked)==blocked,resumePut(blocked.shared)==blocked.shared,
      popped.worker==[2],resumed.ring.length()==cap,resumed.waiting==[],resumed.ring[cap-1]==B::a,
      live.data.cpu.host.batch.rows.get(B::b).sent==4,live.shared.lists.get(B::a)==[B::a],
      deliver(resumed).lists.get(2)==[2],
    }
  }))

  run postIsolatedEndTest = {
    val s = begin(2)
    val parked = publish(s,B::a,record(s,B::a,[]))
    val first = scanData(parked)
    val finalData = moreData(first)
    val rec = record(finalData,B::b,[receiptBytes])
    val ready = publish(finalData,B::b,rec)
    val short = finalData.with("reserve",finalData.reserve.set(B::b,23))
    val writing = issue(acquire(ready,B::b),B::b)
    val metaOp = tag(writing,B::b)
    val partial = settle(writing,B::b,metaOp,W::Count(3))
    val bytes = service(service(partial,B::b,W::Blocked),B::b,W::Count(7))
    val endImage = service(bytes,B::b,W::FlushOk)
    val sending = issue(endImage,B::b)
    val doneOp = tag(sending,B::b)
    val complete = service(settle(sending,B::b,doneOp,W::Count(14)),B::b,W::FlushOk)
    val c = complete.cells.get(B::b)
    assert(and {
      parked.cells.get(B::a).endRecord.length()==1, R::peerParked(finalData.data),first.data.cpu.host.batch.rows.get(B::b).sent==2,
      finalData.data.cpu.host.batch.rows.get(B::b).sent==4,acquire(parked,B::a)==parked,
      publish(short,B::b,rec)==short,publish(ready,B::b,rec)==ready,moreData(ready)==ready,
      settle(writing,B::b,metaOp.with("kind",DataImage),W::Count(3))==writing,
      metaOp.op==doneOp.op, settle(sending,B::b,metaOp,W::Count(3))==sending,
      endImage.cells.get(B::b).wire==receiptBytes,c.wire==receiptBytes.concat(doneBytes),
      c.image.head().phase==W::Flushed,issue(complete,B::b)==complete,
      complete.shared==s.shared,complete.data==finalData.data,
      complete.cells.get(B::a)==parked.cells.get(B::a),
    })
  }
  run postFinalCutRaceTest = {
    val s = begin(1)
    val endRecord = record(s,B::b,[])
    val early = publish(s,B::b,endRecord)
    val dataFirst = publish(scanData(s),B::b,endRecord)
    val endFirst = scanData(early)
    val writing = acquire(endFirst,B::b)
    val failOp = issue(writing,B::b)
    val dead = settle(failOp,B::b,tag(failOp,B::b),W::FailedAfter(2))
    val sent = service(service(writing,B::b,W::Count(14)),B::b,W::FlushOk)
    assert(and {
      acquire(early,B::b)==early,early.cells.get(B::b).wire==[],
      publish(s,B::b,endRecord.with("key",endRecord.key.with("incarnation",7)))==s,
      dataFirst==endFirst,writing.cells.get(B::b).stage==DoneImage,
      dead.cells.get(B::b).wire==[100,97],dead.cells.get(B::b).image.head().phase==W::Abandoned,
      issue(dead,B::b)==dead,sent.cells.get(B::b).wire==doneBytes,sent.shared==s.shared,
    })
  }
  run postNoDataTest = {
    val s = begin(1)
    val clean = B::initial
    val data = R::fromIO(s.data,{batch:clean,writers:Map(
      B::a->W::attach(clean,B::a,1,10),B::b->W::attach(clean,B::b,1,11))})
    val cold = s.with("data",data)
    val ready = publish(cold,B::b,record(cold,B::b,[]))
    val writing = acquire(ready,B::b)
    val done = service(service(writing,B::b,W::Count(14)),B::b,W::FlushOk)
    val nextRow = clean.rows.get(B::b)
    val newer = B::updateRow(clean,B::b,nextRow.with("ctx",nextRow.ctx.with("incarnation",2)))
    val rebound = ready.with("data",R::fromIO(ready.data,{batch:newer,writers:data.writers}))
    assert(and {
      done.cells.get(B::b).wire==doneBytes, done.data.cpu.host.batch.rows.get(B::b).sent==0,
      acquire(rebound,B::b)==rebound, publish(done,B::b,record(done,B::b,[]))==done,
    })
  }
}
