// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
module prompt_admission {
  import structured_batch as B from "./structured_batch"
  import structured_row as R from "./structured_row"
  import structured_fixture as F from "./structured_fixture"

  type Job = { owner: R::Key, lease: int, policy: int, bytes: List[int] }
  type Receipt = { job: Job, complete: bool, ids: List[int] }
  type S = { batch: B::S, jobs: int -> Job, frozen: int -> List[Receipt] }
  pure def start(ctx: R::Context, policy: int, a: List[int], b: List[int]): S = {
    val base = B::initialize(ctx,F::baseline(ctx))
    val busy = B::encodeStart(B::encodeStart(base,B::a),B::b)
    { batch:busy, jobs:B::both.mapBy(i => {owner:B::binding(busy.rows.get(i),i), lease:10+i,
        policy:policy,bytes:if (i==B::a) a else b}), frozen:B::both.mapBy(_ => []) }
  }
  // Two tiny independent tokenizer policies on the alphabet 1,2. In policy
  // 2 the pair 1,2 is one token. All three IDs fit both fixture embeddings.
  pure def reference(policy: int, bytes: List[int]): List[int] =
    bytes.foldl([], (ids,c) =>
      if (ids==[]) [c] else if (policy==2 and c==2 and ids[ids.length()-1]==1)
        ids.slice(0,ids.length()-1).append(3) else ids.append(c))
  pure def finish(j: Job, capacity: int): Receipt = {
    val full = reference(j.policy,j.bytes)
    {job:j,complete:capacity>=full.length(),ids:full.slice(0,if (capacity<full.length()) capacity else full.length())}
  }
  // Empty prompts decline in these two providers. The service can bind a
  // provider that supplies a declared seed ID for successful empty input.
  pure def accept(s: S, c: Receipt): S = {
    val i = c.job.owner.row
    val r = s.batch.rows.get(i)
    if (s.jobs.get(i)!=c.job or r.phase!=B::Encoding or B::binding(r,i)!=c.job.owner
          or not(R::samePlan(c.job.owner.ctx,s.batch.activePlan))) s
    else if (not(c.complete) or c.ids==[]) s.with("batch",B::updateRow(s.batch,i,B::stopCut(r)))
    else {
      val accepted = B::encodeReturn(s.batch,i)
      // Singleton has no prefix command. Its one ID is still the first decode operand.
      val ready = if (c.ids.length()==1)
        B::updateRow(accepted,i,accepted.rows.get(i).with("prefixState",B::Resident)) else accepted
      { ...s,batch:ready,frozen:s.frozen.set(i,[c]) }
    }
  }
  // Freeze these address/ID tuples at packing. Both sample command types
  // require a nonempty input. [] declines a missing or stale operand table.
  pure def operands(s: S, command: B::Command): List[(int,int,int)] = {
    val valid = command.packed.indices().forall(i => {
      val key = command.packed[i].key
      val held = s.frozen.get(key.row)
      val job = s.jobs.get(key.row)
      held.length()==1 and held.head().job==job and job.owner==key and R::samePlan(key.ctx,s.batch.activePlan)
    })
    if (not(valid)) [] else command.packed.foldl([], (xs,m) => {
      val id = m.key.row
      val ids = s.frozen.get(id).head().ids
      val lastPos = ids.length()-1
      val positions = if (command.prefill) range(0,lastPos) else [lastPos]
      positions.foldl(xs,(acc,pos) => acc.append((id,pos,ids[pos])))
    })
  }
  pure def handoff(ctx: R::Context, policy: int): bool = {
    val s = start(ctx,policy,[1,2],[2,1])
    val a = finish(s.jobs.get(B::a),2)
    val b = finish(s.jobs.get(B::b),2)
    val ready = accept(accept(s,b),a)
    val pf = B::issuePacked(ready.batch,if (policy==2) [B::b] else [B::a,B::b],true)
    val pfArgs = operands(ready,pf.fifo.head())
    val resident = B::retire(B::returnPayload(pf,(1,0,0),[]))
    val dec = B::profileRound(resident,7,8)
    val decArgs = operands(ready,dec.fifo.head())
    val done = B::adoptBoth(B::acknowledge(dec,7,8))
    and {
      B::workers(s.batch)==2, ready==accept(accept(s,a),b), accept(ready,a)==ready,
      B::workers(ready.batch)==0, pf.fifo.length()==1, dec.fifo.length()==1,
      pfArgs==(if (policy==2) [(1,0,2)] else [(0,0,1),(1,0,2)]),
      decArgs==(if (policy==2) [(1,1,1),(0,0,3)] else [(1,1,1),(0,1,2)]),
      operands(ready.with("jobs",ready.jobs.set(B::b,b.job.with("lease",22))),dec.fifo.head())==[],
      done.rows.get(B::a).pieces==1, done.rows.get(B::b).pieces==1,
    }
  }
  run bindingAndOperandsTest = assert(handoff(F::regular,1) and handoff(F::narrow,2))

  run failedAndStaleTest = {
    val s = start(F::regular,1,[1,2],[])
    val j = s.jobs.get(B::a)
    val newJob = j.with("lease",j.lease+1)
    val reused = s.with("jobs",s.jobs.set(B::a,newJob))
    val rejected = accept(accept(s,finish(j,1)),finish(s.jobs.get(B::b),2))
    val switched = s.with("batch",s.batch.with("activePlan",F::narrow))
    assert(and {
      accept(reused,finish(j,2))==reused, accept(switched,finish(j,2))==switched,
      accept(reused,finish(newJob,2)).frozen.get(B::a).head().ids==[1,2],
      B::workers(rejected.batch)==0, B::issue(rejected.batch,B::both,true)==rejected.batch,
      rejected.frozen==s.frozen, accept(rejected,finish(j,2))==rejected,
    })
  }
  // Counterexample to origin tags over a mutable shared scratch buffer.
  // A reads ID 0, yields, then reads ID 1 after B re-enters the same carrier.
  run sharedBufferCounterexampleTest = {
    val s = start(F::regular,1,[1,2],[2,1])
    val a = finish(s.jobs.get(B::a),2)
    val b = finish(s.jobs.get(B::b),2)
    val torn = a.with("ids",[a.ids[0],b.ids[1]])
    val bad = accept(s,torn)
    assert(and { a.ids.length()==b.ids.length(), torn.ids==[1,1],
      bad.batch.rows.get(B::a).prefixState==B::Encoded,
      bad.frozen.get(B::a).head().ids!=reference(a.job.policy,a.job.bytes),
      accept(accept(s,b),a).frozen.get(B::a).head().ids==[1,2] })
  }
}
