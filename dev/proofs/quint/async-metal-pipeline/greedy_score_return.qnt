// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
module greedy_score_return {
  import structured_batch as B from "./structured_batch"
  import structured_row as R from "./structured_row"
  import structured_fixture as F from "./structured_fixture"
  import head_routes as H from "./head_routes"
  import token_piece_wave as T from "./token_piece_wave"
  import structured_writer as W from "./structured_writer"

  pure val sign = 2^31
  pure val inf = 2139095040
  pure val bad = 2^64-1
  pure def mag(word: int): int = word%sign
  pure def leaf(width: int,mask: Set[int],t: int,word: int): int =
    if (t<0 or t>=width or not(mask.contains(t))) 0 else if (mag(word)>inf) bad else {
      val r = if (word>=sign) inf-mag(word) else inf+mag(word)
      r*sign+(sign-1-t)+1
    }
  pure def wire(k: int): int =
    if (k==bad) -2 else if (k==0) -1 else sign-1-(k-1)%sign
  pure def imax(a: int,b: int): int = if (a>b) a else b
  pure def device(width: int,mask: Set[int],words: int=>int,parts: List[List[int]]): int =
    wire(parts.foldl(0,(total,ids)=>{
      val lane = ids.foldl(0,(acc,t)=>imax(acc,leaf(width,mask,t,words(t))))
      imax(total,lane)
    }))

  // Independent exact-value ordering of the binary32 encoding.
  pure def value(word: int): int = {
    val m = mag(word)
    val exp = m/(2^23)
    val n = if (exp==0) m else (2^23 + m%(2^23))*2^(exp-1)
    if (word>=sign) -n else n
  }
  pure def serial(width: int,mask: Set[int],words: int=>int,ids: List[int]): int =
    ids.foldl(-1,(best,t)=> if (best== -2 or t<0 or t>=width or not(mask.contains(t))) best
      else if (mag(words(t))>inf) -2 else if (best<0 or value(words(t))>value(words(best)) or
        (value(words(t))==value(words(best)) and t<best)) t else best)

  pure val examples = Set(0,sign,1,sign+1,2^23-1,2^23,inf-1,sign+inf-1,inf,sign+inf,
                           inf+1,sign+inf+1,inf+2^22,2*sign-1)
  run scoreWordsTest = assert(and {
    examples.forall(x=>examples.forall(y=>{
      pure def w(t: int): int = if (t==0) x else y
      val reference = serial(2,Set(0,1),w,[0,1])
      and { device(2,Set(0,1),w,[[1],[],[0]])==reference,
            device(2,Set(0,1),w,[[1,0]])==reference }
    })),
    device(2,Set(0),t=>if (t==0) sign+inf else inf+1,[[1],[0]])==0,
    device(2,Set(),t=>inf+1,[[0,1]])== -1,
    device(sign,Set(sign-1),t=>sign+inf,[[sign-1]])==sign-1,
    device(sign,Set(0),t=>inf,[[0]])==0,
  })

  // Both legacy Metal kernels keep the current winner on an unordered pair.
  // In the dense tree lane 0 holds token 256 and meets lane 1 at the root.
  // The ascending compact list places token 1 in sparse group zero.
  pure def legacyFirst(xs: List[int],words: int=>int): int =
    xs.foldl(-1,(best,t)=>if (best<0 or (mag(words(t))<=inf and mag(words(best))<=inf and
      (value(words(t))>value(words(best)) or (value(words(t))==value(words(best)) and t<best)))) t else best)
  run scoreLegacyTest = {
    pure def w(t: int): int = if (t==1) inf+1 else 0
    assert(and { legacyFirst([256,1],w)==256,legacyFirst([1,256],w)==1,
      device(257,Set(1,256),w,[[256],[1]])== -2 })
  }

  pure def boot(ctx: R::Context): B::S = {
    val s = B::initialize(ctx,F::baseline(ctx))
    val es = s.catalog.entries.foldl([], (xs,e)=>xs.append({ ...e, binary: e.binary+100, kind: H::CheckedDense }))
    val bound = s.with("catalog",s.catalog.with("entries",s.catalog.entries.concat(es)))
    val prompts = B::encodeReturn(B::encodeReturn(B::encodeStart(B::encodeStart(bound,B::a),B::b),B::a),B::b)
    B::throughGpu(prompts,B::both,true)
  }
  pure val start = boot({ ...F::regular, plan: 71, order: 18, checkedScores: true })
  pure def words(k: R::Key,t: int): int =
    if (k.step==0) (if (t==(if (k.row==B::a) 0 else 193)) inf else 0)
    else if (k.row==B::a) (if (t==4) inf+1 else 0)
    else if (k.step==1) (if (t==2) sign else if (t==3) 0 else inf+1)
    else if (t==(if (k.step==2) 193 else 3)) 1 else 0
  pure def submit(s: B::S,ids: List[int]): B::S = B::issuePacked(T::prepare(s,ids.indices().map(i=>ids[i])),ids,false)
  pure def outputs(c: B::Command): List[int] = c.packed.foldl([],(xs,m)=>{
    val ids = range(0,m.key.ctx.domain.rows)
    val lanes = range(0,8).foldl([], (ls,k)=>ls.append(ids.select(t=>t%8==k)))
    xs.append(device(m.key.ctx.domain.rows,m.allowed,t=>words(m.key,t),lanes))
  })
  pure def ticket(c: B::Command): (int,int,int) = B::commandKey(c)
  pure def returned(s: B::S): B::S = { val c = s.fifo.head()
    B::retire(B::returnPayload(s,ticket(c),outputs(c)))
  }
  // Two independent loads of the same code can produce different correct IDs.
  // Reject the first load's catalog even when its physical binary is reusable.
  run scoreRebindTest = {
    val fresh = boot(start.activePlan.with("weights",314))
    val x = submit(start,[B::a])
    val y = submit(fresh,[B::a])
    val p = x.fifo.head()
    val q = y.fifo.head()
    // A one-column projection, hidden value 1, zero bias. Absent weights
    // are +0; a stored 1.0 times the common hidden is exactly 1.0.
    val images = Map(start.activePlan.weights -> Map(0 -> 1065353216), fresh.activePlan.weights -> Map(1 -> 1065353216))
    pure def projected(m: R::Mask,t: int): int = {
      val column = images.get(m.key.ctx.weights)
      if (column.keys().contains(t)) column.get(t) else 0
    }
    pure def selectLoaded(m: R::Mask): int = device(m.key.ctx.domain.rows,m.allowed,t=>projected(m,t),
      [[1],range(0,m.key.ctx.domain.rows).select(t=>t!=1)])
    pure def reference(m: R::Mask): int = serial(m.key.ctx.domain.rows,m.allowed,t=>projected(m,t),range(0,m.key.ctx.domain.rows))
    val oldWord = selectLoaded(p.packed.head())
    val word = selectLoaded(q.packed.head())
    val oldResult = B::retire(B::returnPayload(x,ticket(p),[oldWord]))
    val newResult = B::retire(B::returnPayload(y,ticket(q),[word]))
    assert(and { p.entry==q.entry and q.entry.head().kind==H::CheckedDense,
      oldWord==0 and oldWord==reference(p.packed.head()), word==1 and word==reference(q.packed.head()),
      oldResult.rows.get(B::a).result.head().value==0,
      newResult.rows.get(B::a).result.head().value==1,
      H::selectEntry(start.catalog,fresh.activePlan,q.packed)==[],
      H::selectEntry(F::baseline(fresh.activePlan),fresh.activePlan,q.packed)==[],
    })
  }
  run scorePeerTest = {
    val pair = [B::b,B::a]
    val first = returned(submit(start,pair))
    val pending = submit(T::take(T::take(first,B::a),B::b),pair)
    val cmd = pending.fifo.head()
    val after = returned(pending)
    val ar = after.rows.get(B::a)
    val ready = T::take(after,B::b)
    val sockets = {batch:ready,writers:Map(B::b->W::attachWith(ready,B::b,1,11,T::frame))}
    val one = T::flush(sockets,B::b)
    val three = T::take(returned(submit(one.batch,[B::b])),B::b)
    val four = T::take(returned(submit(three,[B::b])),B::b)
    val done = T::flush(W::nextCutWith(one.with("batch",four),B::b,T::frame),B::b)
    val aMask = cmd.packed[1]
    val wrong = B::retire(B::returnPayload(pending,ticket(cmd),[2,4]))
    val old = B::retire(B::returnPayload(pending.with("activePlan",start.activePlan.with("weights",99)),ticket(cmd),[2,-2]))
    val replacement = B::emptyRow(start.activePlan.with("incarnation",19))
    val reused = returned(B::updateRow(pending,B::a,replacement))
    val truncated = B::retire(B::returnPayload(pending,ticket(cmd),[2]))
    assert(and {
      outputs(cmd)==[2,-2],cmd.entry.head().kind==H::CheckedDense,
      ar.scoreFault==[(R::source(cmd.slot,cmd.epoch,1,aMask.key),B::EligibleNaN)],
      ar.phase==B::RowError and ar.cursor==ar.sealedCursor and ar.pieces==0 and ar.committed==0 and ar.outbox==[] and not(ar.held),
      after.rows.get(B::b).phase==B::Review, after.rows.get(B::b).scoreFault==[],
      B::retire(B::returnPayload(after,ticket(cmd),[0,0]))==after,
      done.batch.rows.get(B::a)==ar, done.batch.rows.get(B::b).sent==4,
      one.writers.get(B::b).accepted==[100,97,116,97,58,32,91,49,50,10,10],
      done.writers.get(B::b).accepted==[100,97,116,97,58,32,44,49,50,93,10,10],
      old.fifo==[] and old.rows==pending.rows,
      reused.rows.get(B::a)==replacement and reused.rows.get(B::b)==after.rows.get(B::b),
      B::signalTicket(pending,ticket(cmd))==pending,
      B::both.forall(id=>truncated.rows.get(id).scoreFault.head()._2==B::MalformedResult),
      T::take(wrong,B::a).rows.get(B::a).committed==2,
      B::readScore(aMask,-1)==B::ScoreFailure(B::MalformedResult),
      B::readScore(aMask,-3)==B::ScoreFailure(B::MalformedResult),
      B::readScore(aMask.with("allowed",Set()),-1)==B::ScoreFailure(B::NoEligible),
    })
  }
  run scoreSealedPrefixTest = {
    val first = returned(submit(start,[B::b]))
    val two = T::take(returned(submit(T::take(first,B::b),[B::b])),B::b)
    val flushed = T::flush({ batch:two,writers:Map(B::b->W::attachWith(two,B::b,1,11,T::frame)) },B::b)
    val three = T::take(returned(submit(flushed.batch,[B::b])),B::b)
    val pending = submit(three,[B::b])
    val cmd = pending.fifo.head()
    val mask = cmd.packed.head()
    val result = device(mask.key.ctx.domain.rows,mask.allowed,t=>if (t==3) inf+1 else inf,[range(0,256)])
    val failed = B::retire(B::returnPayload(pending,ticket(cmd),[result]))
    val row = failed.rows.get(B::b)
    assert(and { result== -2, three.rows.get(B::b).pieces==3, row.scoreFault.head()._2==B::EligibleNaN,
      row.pieces==2, row.committed==2, row.sent==2, row.sealedCursor==3, row.cursor==3, row.staging==[] and row.outbox==[],
      row.lastWrite==flushed.batch.rows.get(B::b).lastWrite, failed.rows.get(B::a)==start.rows.get(B::a),
      flushed.writers.get(B::b).accepted==[100,97,116,97,58,32,91,49,50,10,10],
    })
  }
}
