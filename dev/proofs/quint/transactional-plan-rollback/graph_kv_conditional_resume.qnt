// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
module graph_kv_conditional_resume {
  pure val leaves = 0.to(2)
  pure val jobs = 0.to(7)
  pure def path(leaf:int): List[int] = [0,1,2+2*leaf,3+2*leaf]
  // Number of stages still needed from the longest completed strict prefix.
  pure def remaining(leaf:int, done:Set[int]): int = {
    val ordered = path(leaf)
    val prefix = ordered.indices().filter(i =>
      0.to(i).forall(j => done.contains(ordered.nth(j))))
    ordered.length()-prefix.size()
  }
  pure def need(live:Set[int],late:int): Set[int] = live.fold(Set(),(nodes,leaf) => {
    val ordered = path(leaf)
    nodes.union(ordered.indices().filter(i => i+late<ordered.length()).map(i => ordered.nth(i)))
  })
  run cutTest = assert(leaves.powerset().forall(live => 0.to(4).forall(late =>
    jobs.powerset().forall(done =>
      live.forall(i => remaining(i,done)<=late) == need(live,late).subseteq(done)))))

  run hedgeTest = assert(0.to(5).forall(r => 0.to(12).forall(s => {
    val h = if (2*r>s) 2*r-s else 0
    val x = h/2
    val y = (h+1)/2
    x<=r and y<=r and x+y+s>=2*r and
    0.to(r).forall(i => 0.to(r).forall(j =>
      i+j+s<2*r or i>=y or j>=y))
  })))

  pure val addresses = 0.to(3)
  pure def shape(ones:Set[int], family:Set[int]):int =
    if (ones.intersect(family)==Set()) 0 else if (family.subseteq(ones)) 2 else 1
  run editsTest = assert(addresses.powerset().forall(ones => addresses.forall(i => {
    val without = ones.exclude(Set(i))
    val clearCount = ones.size()-(if (ones.contains(i)) 1 else 0)
    without.size()==clearCount and without.union(Set(i)).size()==clearCount+1
  })) and shape(Set(0),addresses)==shape(Set(0,1),addresses) and
    shape(Set(),addresses)!=shape(Set(1),addresses) and
    // With no old bit a clear of address 0 has different effects on equal counts.
    Set(0).size()==Set(1).size() and Set(0).exclude(Set(0)).size()!=Set(1).exclude(Set(0)).size())

  run replyTest = assert(addresses.powerset().forall(p => addresses.powerset().forall(q =>
    (addresses.forall(i => shape(p,Set(i))==shape(q,Set(i))))==(p==q))) and
    shape(Set(0,1),addresses)==shape(Set(2,3),addresses) and
    Set(0,1).contains(0)!=Set(2,3).contains(0))

  pure val ordered = 0.to(5)
  pure def edges(ones:Set[int]):Set[int] =
    0.to(4).filter(i => ones.contains(i)!=ones.contains(i+1))
  run intervalTest = assert(ordered.powerset().forall(p =>
    ordered.forall(lo => ordered.filter(hi => hi>=lo).forall(hi => {
      val inside = ordered.filter(j => lo<=j and j<=hi)
      val uniform = inside.forall(j => p.contains(j)==p.contains(lo))
      uniform==edges(p).forall(i => i<lo or i>=hi)
    })) and ordered.forall(j => {
      val flipped = if (p.contains(j)) p.exclude(Set(j)) else p.union(Set(j))
      val touched = Set(j-1,j)
      edges(flipped).exclude(touched)==edges(p).exclude(touched)
    })) and not(Set(1).contains(0)) and not(Set(1).contains(2)) and edges(Set(1)).contains(0) and
    edges(ordered)==edges(Set()))

  type Index = { rev:int, ones:Set[int], count:int }
  // The source supplies the qualified old bit; the bitmap is a reference
  // witness here. Failing the base check preserves only the previous cut.
  pure def patch(s:Index,base:int,i:int,newBit:bool):Index = {
    val oldBit = s.ones.contains(i)
    if (s.rev!=base) s else
      { rev:base+1, ones:if (newBit) s.ones.union(Set(i)) else s.ones.exclude(Set(i)),
        count:s.count-(if (oldBit) 1 else 0)+(if (newBit) 1 else 0) }
  }
  run versionTest = assert(addresses.powerset().forall(ones => addresses.forall(i =>
    Set(true,false).forall(v => {
      val s = {rev:4,ones:ones,count:ones.size()}
      val t = patch(s,4,i,v)
      patch(t,4,i,v)==t and patch(s,5,i,v)==s and t.count==t.ones.size() and
      t.rev==5 and patch(s,5,i,v).rev!=6
    }))))

  // A completed pure stage carries its label and plan cut. A real receipt
  // carries an address, a generation and an opaque payload for the final step.
  type State = { cache:Set[int], live:bool, fresh:bool, received:bool, commits:int }
  pure val start: State = { cache:Set(), live:true, fresh:true, received:false, commits:0 }
  pure def event(s:State, e:int, target:int): State = {
    val t = if (e==0 or e==1) s.with("cache",s.cache.union(Set(e)))
      else if (e==2) s.with("received",true)
      else if (e==3) s.with("live",false)
      else if (e==4) s.with("fresh",false)
      else s // delayed receipt belonging to another epoch
    if (t.live and t.fresh and t.received and t.cache.contains(target) and t.commits==0)
      t.with("commits",1) else t
  }
  run observationTest = assert(0.to(1).forall(target => {
    val events = 0.to(5)
    events.forall(i => events.forall(j => events.forall(k => {
      val s = [i,j,k].foldl(start,(acc,e) => event(acc,e,target))
      val seen = Set(i,j,k)
      val eligible = seen.contains(target) and seen.contains(2)
      val invalid = seen.contains(3) or seen.contains(4)
      s.commits<=1 and (s.commits==0 or eligible) and
      (invalid or ((s.commits==1)==eligible))
    }))) and
    [4,target,2].foldl(start,(s,e) => event(s,e,target)).commits==0 and
    [3,target,2].foldl(start,(s,e) => event(s,e,target)).commits==0 and
    [target,5].foldl(start,(s,e) => event(s,e,target)).commits==0
  }))

  // The final stage must consume the actual receipt on all active paths.
  pure def cost(n:int,active:int,uniform:int,overhead:int):int = {
    val single = 4*(4+3)
    val both = 4*(4+3+3) + 6
    2*n + (2+4)*active + single*uniform + both*(n-uniform) + overhead
  }
  run ledgerTest = assert(cost(12,9,0,0)==630 and cost(12,9,5,64+2*6+12)==628 and
    cost(12,9,4,88)==646 and cost(12,9,5,2*12)==564 and
    0.to(12).forall(h => (cost(12,9,h,88)<630)==(h>=5)) and
    (32+32+8)==72 and (32+1+32+1)==66)

  run wireTest = assert({
    val cuts = [Set(0),Set(),Set(),Set(0),Set(0),Set(0,1),
                Set(0),Set(),Set(),Set(),Set(0),Set(0)]
    val changes = 1.to(11).mapBy(i => {
      val old = cuts.nth(i-1)
      val fresh = cuts.nth(i)
      old.exclude(fresh).size()+fresh.exclude(old).size()
    })
    val edits = 1.to(11).fold(0,(sum,i) => sum+changes.get(i))
    val uniform = cuts.indices().filter(i => cuts.nth(i)==Set()).size()
    val framing = 32+12*32
    edits==6 and uniform==5 and 1.to(11).forall(i => changes.get(i)<=1) and
    framing+12*8==512 and framing+uniform+8*(12-uniform)==477 and
    framing+8+edits==430 and framing+cuts.nth(0).size()+edits==423
  })
}
