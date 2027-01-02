// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
module shared_org_move {
  // Stable rank IDs. Moving scope 3 (whose nested scope is 4) leaves the
  // individual task values and their ranking unchanged.
  pure val ranks = [0,1,2,3,4,5,6]
  pure val moved = Set(0,3,5)
  pure val scopes = 0.to(5)
  pure val external = Set(0,1,2,5)
  pure def innerPath(r:int):Set[int] = if (r==3) Set(3,4) else Set(3)
  pure def stationary(r:int):Set[int] =
    if (r==1 or r==6) Set(0,2) else if (r==2) Set(0,5) else Set(0,1)
  pure def path(parent:int,r:int):Set[int] =
    if (moved.contains(r)) Set(0,parent).union(innerPath(r)) else stationary(r)
  pure def first(xs:List[int],k:int):List[int] = xs.slice(0,if (k<xs.length()) k else xs.length())
  pure def selected(p:int,q:int,denied:Set[int],hidden:Set[int]):List[int] =
    ranks.foldl([], (a,r) => {
      val chain = path(p,r)
      if (chain.contains(q) and chain.intersect(denied)==Set() and not(hidden.contains(r))) a.append(r) else a
    })
  pure def allowed(p:int,denied:Set[int]):bool = Set(0,p).intersect(denied)==Set()
  pure def changedKeys(a:int,b:int,denied:Set[int]):Set[int] = {
    val old = if (allowed(a,denied)) Set(0,a) else Set()
    val fresh = if (allowed(b,denied)) Set(0,b) else Set()
    old.exclude(fresh).union(fresh.exclude(old)).union(
      if (allowed(a,denied)==allowed(b,denied)) Set() else Set(33))
  }
  pure def key(q:int):int = if (external.contains(q)) q else 33
  pure def partition(xs:List[int],within:Set[int]):List[int] =
    xs.foldl([], (a,r) => if (within.contains(r)) a.append(r) else a)
  // Independent bounded merge of two sorted children. Only saved heads
  // participate; the reference above enumerates every reachable task.
  pure def combine(xs:List[int],ys:List[int],k:int):List[int] =
    1.to(k).fold({a:xs,b:ys,out:[]}, (s,i) =>
      if (s.a==[] and s.b==[]) s
      else if (s.a==[]) {...s,b:s.b.tail(),out:s.out.append(s.b.head())}
      else if (s.b==[]) {...s,a:s.a.tail(),out:s.out.append(s.a.head())}
      else if (s.a.head()<s.b.head()) {...s,a:s.a.tail(),out:s.out.append(s.a.head())}
      else {...s,b:s.b.tail(),out:s.out.append(s.b.head())}).out
  pure def repaired(a:int,b:int,q:int,denied:Set[int],hidden:Set[int],k:int):List[int] = {
    val old = selected(a,q,denied,hidden)
    if (not(changedKeys(a,b,denied).contains(key(q)))) first(old,k)
    else {
      val side = first(partition(old,0.to(6).exclude(moved)),k)
      // Summarize moved rows by stable local rights, independent of parent.
      val inside = ranks.foldl([], (acc,r) =>
        if (moved.contains(r) and not(hidden.contains(r)) and innerPath(r).intersect(denied)==Set()
          and (external.contains(q) or innerPath(r).contains(q))) acc.append(r) else acc)
      val admit = allowed(b,denied) and (not(external.contains(q)) or Set(0,b).contains(q))
      combine(side,if (admit) first(inside,k) else [],k)
    }
  }
  run moveAndGrantTest = assert(Set(1,2,5).forall(a => Set(1,2,5).forall(b =>
    Set(1,2,4).powerset().forall(d => Set(Set(),Set(0,4)).forall(h => scopes.forall(q =>
      repaired(a,b,q,d,h,2)==first(selected(b,q,d,h),2)))))))
  run rankBoundaryTest = assert(0.to(5).forall(k => scopes.forall(q =>
    repaired(1,2,q,Set(1),Set(),k)==first(selected(2,q,Set(1),Set()),k))))
  pure def example(parent:int,denied:Set[int]):List[List[int]] =
    [0,1,2,4,5].foldl([], (rows,q) => rows.append(first(selected(parent,q,denied,Set()),2)))
  run publishedExampleTest = assert(
    example(1,Set())==[[0,1],[0,3],[1,6],[3],[2]] and example(2,Set())==[[0,1],[4],[0,1],[3],[2]] and
    example(1,Set(2))==[[0,2],[0,3],[],[3],[2]] and example(2,Set(2))==[[2,4],[4],[],[],[2]])
  run missingSubscriptionsTest = assert({
    val d = Set(2)
    // An outer symmetric-difference-only index loses the root and the
    // already subscribed inner scopes when permission changes at the move.
    changedKeys(1,2,d)==Set(0,1,33) and
      first(selected(1,0,d,Set()),1)!=first(selected(2,0,d,Set()),1) and
      first(selected(1,4,d,Set()),1)==[3] and selected(2,4,d,Set())==[] and
      changedKeys(1,2,Set())==Set(1,2) and changedKeys(1,1,Set())==Set()
  })
  run insufficientSummaryTest = assert({
    val old1 = combine([0],[4],1)
    val old2 = combine([0],[6],1)
    old1==old2 and combine([],[4],1)!=combine([],[6],1) and
      // Truncating a shared summary before applying local rights loses the
      // first authorized result. So can assuming physical document order.
      partition(first([0,3,5],1),Set(3,5))!=first(partition([0,3,5],Set(3,5)),1) and
      first([0,1],1)!=first([1,0],1)
  })
  // Revoke precisely the edge into subtree 3 without moving it or changing
  // any sibling permission. Compare against a full ancestor-deny evaluation.
  run edgeRevokeTest = assert(scopes.forall(q => {
    val before = selected(1,q,Set(),Set())
    val reference = selected(1,q,Set(3),Set())
    val candidate = Set(0,1,33).contains(key(q))
    val patched = if (candidate) first(partition(before,0.to(6).exclude(moved)),2) else first(before,2)
    patched==first(reference,2) and (candidate or before==reference)
  }))
}
