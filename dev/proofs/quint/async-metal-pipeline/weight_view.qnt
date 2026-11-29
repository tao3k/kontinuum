// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
module weight_view {
  import structured_batch as B from "./structured_batch"
  import structured_row as R from "./structured_row"
  import structured_fixture as F from "./structured_fixture"
  import head_routes as H from "./head_routes"
  import structured_writer as W from "./structured_writer"
  type Packing = Split | ScaleFirst
  type Decode = HalfProduct | FloatProduct
  type Image = { weights: int, generation: int, layout: Packing, bytes: List[int] }
  type Reader = { entry: H::Entry, layout: Packing, policy: Decode, weights: int, generation: int }
  pure val ctx = { ...F::regular, domain: { rows: 2, mapped: Set((0,1)), controls: Set() } }

  // Two anonymous normalized rows. Hidden B selects column 0, A column 1.
  pure def codes(t: int, i: int): int =
    if (i==31) 15 else if (t==0 and i==0) 11 else if (t==1 and i<2) 10 else 8
  pure def scale(weights: int,t: int): int =
    if (weights==ctx.weights) (if (t==0) 15361 else 15874)
    else if (weights==ctx.weights+2 and t==1) 16128 else (if (t==0) 15360 else 15872)
  pure def encodedBlock(t: int): List[int] = range(0,16).foldl([],(xs,i)=>
    xs.append(codes(t,2*i)+16*codes(t,2*i+1)))
  pure def scaleBytes(weights: int,t: int): List[int] = [scale(weights,t)%256,scale(weights,t)/256]
  pure def preparedFor(weights: int,l: Packing): Image = {
    weights: weights, generation: 3, layout: l,
    bytes: if (l==Split) encodedBlock(0).concat(encodedBlock(1)).concat(scaleBytes(weights,0)).concat(scaleBytes(weights,1))
       else scaleBytes(weights,0).concat(encodedBlock(0)).concat(scaleBytes(weights,1)).concat(encodedBlock(1))
  }
  pure def prepared(l: Packing): Image = preparedFor(ctx.weights,l)
  pure def makeReader(l: Packing,n: int,sparse: bool,policy: Decode): Reader = {
    weights: ctx.weights, generation: 3, layout: l, policy: policy,
    entry: { binary: (if (policy==FloatProduct) 60 else if (sparse) 40 else 50)+n, kind: if (sparse) H::Gather else H::Dense,
             order: ctx.order, rows: n, cap: 2, packTicks: 1, deviceTicks: if (sparse) 1 else 3 }
  }
  pure def unpack(img: Image,t: int,i: int): (int,int) = {
    val b = img.bytes[(if (img.layout==Split) 16*t else 18*t+2)+i/2]
    val off = if (img.layout==Split) 32+2*t else 18*t
    (if (i%2==0) b%16 else b/16, img.bytes[off]+256*img.bytes[off+1])
  }
  // All fixture scales are in [1,2); products are nonnegative and below 16.
  // Unit size is 1/1024. Round at the spacing of the product's binary16 binade.
  pure def rounded(n: int, p: Decode): int = {
    val gap = if (n<2048) 1 else if (n<4096) 2 else if (n<8192) 4 else 8
    val lo = n/gap
    val rem = n%gap
    if (p==FloatProduct) n else gap*(if (2*rem>gap or (2*rem==gap and lo%2==1)) lo+1 else lo)
  }
  pure def units(x: (int,int)): int = (x._1-8)*(1024+x._2-15360)
  pure def usedPairs(img: Image): Set[(int,int)] =
    0.to(1).fold(Set(),(pairs,t)=>pairs.union(0.to(31).map(i=>unpack(img,t,i))))
  pure def accepts(img: Image, r: Reader): bool =
    if (r.weights!=img.weights or not(ctx.weights.to(ctx.weights+2).contains(img.weights)) or
        r.generation!=img.generation or r.layout!=img.layout or img.bytes!=preparedFor(img.weights,img.layout).bytes)
      false
    else r.policy==HalfProduct or usedPairs(img).forall(x=>rounded(units(x),HalfProduct)==rounded(units(x),r.policy))
  pure def score(img: Image, p: Decode,t: int,branch: int): int =
    rounded(units(unpack(img,t,if (branch==B::b) 0 else 1)),p)
  pure def pick(img: Image,r: Reader,m: R::Mask): int =
    m.allowed.fold(-1,(best,t)=> if (best<0 or score(img,r.policy,t,m.key.row)>score(img,r.policy,best,m.key.row) or
       (score(img,r.policy,t,m.key.row)==score(img,r.policy,best,m.key.row) and t<best)) t else best)

  pure def residentOn(weights: int, instance: int): B::S = {
    val loaded = ctx.with("weights",weights)
    val st = B::initialize(loaded,F::baseline(loaded)).with("instance",instance)
    val prompts = B::encodeReturn(B::encodeReturn(B::encodeStart(B::encodeStart(st,B::a),B::b),B::a),B::b)
    B::throughGpu(prompts,B::both,true)
  }
  pure def resident(weights: int): B::S = residentOn(weights,1)
  pure val opening = resident(ctx.weights)
  pure def wordMasks(s: B::S, ids: List[int]): B::S =
    B::scan(ids.foldl(ids.foldl(s,(acc,id)=>B::startMask(acc,id)),(pending,id)=>{
      val key = B::binding(pending.rows.get(id),id)
      R::shards(id).fold(pending,(part,i)=>B::storeShard(part,id,key,i,
        Set(0,1).filter(t=>t/R::tokenWidth(key)==i)))
    }))
  // This witness walks one command at a time. Bind the prepared view and
  // qualified reader at issue. The callback never looks up a replacement.
  type Hold = { image: Image, reader: Reader, ticket: (int,int,int) }
  type Flight = { batch: B::S, holds: List[Hold] }
  // This finite world has one resource ID. Its generation distinguishes reuse.
  type ViewKey = (int,int,Packing)
  type Prepared = { image: Image, readers: List[Reader] }
  pure def keyOf(img: Image): ViewKey = (img.weights,img.generation,img.layout)
  pure def qualify(img: Image, readers: List[Reader]): Prepared =
    {image: img, readers: readers.select(r=>accepts(img,r))}
  pure def command(s: B::S, ids: List[int], current: ViewKey, qualified: Prepared): Flight = {
    val ready = wordMasks(s,ids)
    val img = qualified.image
    val eligible = if (current==keyOf(img) and current._1==s.activePlan.weights) qualified.readers else []
    val es = eligible.foldl([], (entries,r)=>entries.append(r.entry))
    val bound = ready.with("catalog",ready.catalog.with("entries",es))
    val issued = B::issuePacked(bound,ids,false)
    val holds = if (issued==bound) [] else {
      val c = issued.fifo[issued.fifo.length()-1]
      [{ image: img, reader: eligible.select(r=>c.entry==[r.entry]).head(), ticket: B::commandKey(c) }]
    }
    {batch: issued, holds: holds}
  }
  // Each cut carries a two-digit string. The tokenizer maps IDs 0 and 1
  // to ASCII digits. The owner accepts one digit per parser transition.
  pure def digitReview(r: B::Row,t: int): B::ReviewData = {
    val digit = Set(0,1).contains(t)
    {successor:if (digit) [(r.cursor+1)%2] else [],bytes:if (digit) [48+t] else [],canSeal:r.cursor==1}
  }
  pure def review(s: B::S,id: int): B::S = {
    val checked = B::startCheck(s,id)
    val row = checked.rows.get(id)
    if (row.phase!=B::Checking or row.result.length()!=1) s else {
      val t = row.result.head().value
      val data = digitReview(row,t)
      B::accept(B::deliverReview(checked,id,row.origin,t,data.successor,data.bytes,data.canSeal),id)
    }
  }
  pure def complete(flight: Flight): B::S = {
    val s = flight.batch
    val cmd = s.fifo.head()
    val original = flight.holds.head()
    val values = cmd.packed.foldl([],(xs,m)=>xs.append(pick(original.image,original.reader,m)))
    val result = B::retire(B::returnPayload(s,original.ticket,values))
    cmd.packed.foldl(result,(acc,m)=>review(acc,m.key.row))
  }
  pure def frame(ps: List[B::Piece]): List[int] =
    [100,97,116,97,58,32,34].concat(W::fixture(ps)).concat([34,10,10])
  pure def writer(s: B::S,id: int): W::Writer =
    W::attachWith(s,id,s.rows.get(id).ctx.incarnation,10+id,ps=>frame(ps))
  pure def flushB(s: W::World): W::World =
    W::service(W::service(W::service(s,B::b,W::Count(5)),B::b,W::Count(7)),B::b,W::FlushOk)

  run weightBytesTest = assert(Set(Split,ScaleFirst).forall(l=>{
    val img = prepared(l)
    val reader = makeReader(l,2,true,HalfProduct)
    val damaged = img.with("bytes",img.bytes.replaceAt(1,255))
    and {
      accepts(img,reader),not(accepts(damaged,reader)),
      not(accepts(img.with("bytes",img.bytes.slice(0,35)),reader)),
      not(accepts(img.with("bytes",img.bytes.replaceAt(if (l==Split) 35 else 19,0)),reader)),
      not(accepts(img.with("generation",4),reader)),not(accepts(img.with("weights",99),reader)),
      not(accepts(img,makeReader(l,2,true,FloatProduct))),
      not(accepts(img.with("layout",if (l==Split) ScaleFirst else Split),reader)),
      0.to(1).forall(t=>0.to(31).forall(i=>unpack(img,t,i)==(codes(t,i),scale(ctx.weights,t)))),
      score(img,HalfProduct,0,B::b)==3076, score(img,HalfProduct,1,B::b)==3076,
      score(img,FloatProduct,0,B::b)==3075, score(img,FloatProduct,1,B::b)==3076,
    }
  }))

  run weightRebindTest = assert(Set(Split,ScaleFirst).forall(l=>{
    val w = ctx.weights+1
    val img = preparedFor(w,l)
    val sparse = makeReader(l,2,true,FloatProduct).with("weights",w)
    val cap = qualify(img,[sparse])
    val compatible = command(resident(w),[B::b,B::a],keyOf(img),cap)
    val old = makeReader(l,2,true,FloatProduct)
    and {
      not(accepts(prepared(l),old)), not(accepts(img,old)), accepts(img,sparse),
      usedPairs(img).size()==6,
      compatible.batch.fifo.head().entry==[sparse.entry], compatible.holds.head().image==img,
      command(opening,[B::b,B::a],keyOf(img),cap).batch.fifo==[],
      complete(compatible).rows.get(B::b).staging.head().value==0,
      complete(compatible).rows.get(B::a).staging.head().value==1,
    }
  }))

  run weightBatchTest = assert(Set(Split,ScaleFirst).forall(l=>{
    val img = prepared(l)
    val dense = makeReader(l,2,false,HalfProduct)
    val fast = makeReader(l,2,true,HalfProduct)
    val unsafe = makeReader(l,2,true,FloatProduct)
    val solo = makeReader(l,1,false,HalfProduct)
    val registered = qualify(img,[unsafe,dense,solo])
    val current = keyOf(img)
    val ids = [B::b,B::a]
    val first = command(opening,ids,current,registered)
    val admitted = command(opening,ids,current,qualify(img,[fast]))
    val gone = complete(first.with("batch",first.batch.with("activePlan",ctx.with("weights",99))))
    val step1 = complete(first)
    val step2 = complete(command(step1,ids,current,registered))
    val sockets = { batch: step2, writers: Map(B::a->writer(step2,B::a),B::b->writer(step2,B::b)) }
    val parked = W::service(W::service(sockets,B::a,W::Count(1)),B::a,W::Blocked)
    val firstFlush = flushB(parked)
    val blockedA = firstFlush.batch
    val step3 = complete(command(blockedA,[B::b],current,registered))
    val sealed = complete(command(step3,[B::b],current,registered))
    val finalFlush = flushB(W::putWriter(firstFlush.with("batch",sealed),B::b,writer(sealed,B::b)))
    val step4 = finalFlush.batch
    and {
      first.batch.fifo.head().entry==[dense.entry], admitted.batch.fifo.head().entry==[fast.entry],
      complete(admitted).rows==step1.rows,
      command(opening,ids,current,qualify(img,[unsafe])).batch.fifo==[],
      command(opening,ids,keyOf(img.with("generation",4)),registered).holds==[],
      gone.fifo==[] and gone.rows==first.batch.rows,
      pick(img,unsafe,first.batch.fifo.head().packed[0])==1, pick(img,dense,first.batch.fifo.head().packed[0])==0,
      step2.rows.get(B::a).outbox.foldl([], (xs,p)=>xs.append(p.value))==[1,1],
      step2.rows.get(B::b).outbox.foldl([], (xs,p)=>xs.append(p.value))==[0,0],
      firstFlush.writers.get(B::b).accepted==[100,97,116,97,58,32,34,48,48,34,10,10],
      finalFlush.writers.get(B::b).accepted==firstFlush.writers.get(B::b).accepted,
      finalFlush.writers.get(B::b).phase==W::Flushed,
      finalFlush.writers.get(B::a)==parked.writers.get(B::a), parked.writers.get(B::a).accepted==[100],
      B::startMask(blockedA,B::a)==blockedA, step4.rows.get(B::a)==blockedA.rows.get(B::a),
      step4.rows.get(B::b).sent==4, step4.rows.get(B::b).lastWrite.foldl([], (xs,p)=>xs.append(p.value))==[0,0],
      command(blockedA,[B::b],current,qualify(img,[unsafe,dense])).batch.fifo==[],
    }
  }))
}
