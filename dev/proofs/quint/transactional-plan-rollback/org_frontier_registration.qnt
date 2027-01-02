// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
module org_frontier_registration {
  // Root 0 is the authoritative original registry. 8 and 9 are sibling
  // appends at the same sequence height. 89 is 8 followed by 9. Each
  // descriptor carries its exact parent, child and added alternative.
  type Record = {parent:int, child:int, peer:int}
  pure val absent = {parent:-1,child:-1,peer:-1}
  pure val e8 = {parent:0,child:8,peer:8}
  pure val e9 = {parent:0,child:9,peer:9}
  pure val e89 = {parent:8,child:89,peer:9}
  pure def seal(rootId:int):Record =
    if (rootId==8) e8 else if (rootId==9) e9 else if (rootId==89) e89 else absent
  pure val families = 0.to(13)
  // Independent full traversal of the ACTIVE control paths at the cut.
  pure def cold(rootId:int,doc:int):Set[int] =
    families.filter(q => doc==1 or q<2 or
      (q==8 and Set(8,89).contains(rootId)) or (q==9 and Set(9,89).contains(rootId)))
  type Index = {root:int, direct:Set[int], writes:int}
  pure val boot:Index = {root:0,direct:cold(0,2),writes:0}
  pure val unknown:Index = {root:-1,direct:Set(),writes:0}
  pure def replay(idx:Index,target:int,entry:Record):Index =
    if (idx.root==target and idx.root>=0) idx
    else if (idx.root>=0 and entry!=absent and entry.parent==idx.root and
      entry.child==target and seal(target)==entry)
      {root:target,direct:idx.direct.union(Set(entry.peer)),writes:idx.writes+1}
    else unknown

  type State = {doc:int, live:int, retained:bool, notified:bool, base:Index,
                sampleDoc:int, sampleHead:int, finished:bool, draft:Index,
                cut:bool, accepted:bool, correct:bool}
  pure def start(idx:Index):State =
    {doc:1,live:0,retained:false,notified:false,base:idx,sampleDoc:0,sampleHead:-1,
      finished:false,draft:unknown,cut:false,accepted:false,correct:false}
  pure val ops = Set("edit","activate","notify","prune","sample","repair","evict")
  pure def shown(idx:Index,doc:int):Set[int] = if (doc==1) families else idx.direct
  pure def step(s:State,e:str):State =
    if (s.cut) s
    else if (e=="edit") {...s,doc:2}
    // Publishing the source root both enables the path and seals its
    // discoverable record. Notifications can arrive later or never arrive.
    else if (e=="activate" and s.live==0) {...s,live:8,retained:true}
    else if (e=="notify" and s.live==8) {...s,notified:true}
    else if (e=="prune" and s.live==8) {...s,retained:false}
    else if (e=="sample" and s.sampleHead<0) {...s,sampleHead:s.live,sampleDoc:s.doc}
    else if (e=="repair" and s.sampleHead>=0 and not(s.finished)) {
      val entry = if (s.notified) e8 else if (s.retained and s.sampleHead==s.live)
        seal(s.sampleHead) else absent
      {...s,finished:true,draft:replay(s.base,s.sampleHead,entry)}
    }
    else if (e=="evict") {
      val adopt = s.finished and s.draft.root==s.live and s.sampleDoc==s.doc
      {...s,cut:true,accepted:adopt,correct:shown(s.draft,s.sampleDoc)==cold(s.live,s.doc)}
    }
    else s
  pure def expand(ss:Set[State]):Set[State] = ss.map(s => ops.map(e => step(s,e))).flatten()
  pure val reached = 1.to(8).fold(Set(start(boot),start(unknown)),(ss,i) => expand(ss))
  pure def path(idx:Index,es:List[str]):State = es.foldl(start(idx),step)
  run publicationFenceTest = assert(expand(reached)==reached and reached.forall(s =>
    (not(s.accepted) or (s.correct and s.base.root>=0)) and
    s.draft.writes<=1 and
    (not(s.accepted and s.doc==2 and s.live==8) or s.draft.direct==Set(0,1,8))))
  run silentPublicationTest = assert({
    val early = path(boot,["edit","sample","repair","evict"])
    val raced = path(boot,["edit","sample","repair","activate","evict"])
    val silent = path(boot,["activate","edit","sample","repair","evict"])
    val reversed = path(boot,["edit","activate","sample","repair","evict"])
    val lateDoc = path(boot,["activate","sample","repair","edit","evict"])
    val noBase = path(unknown,["edit","activate","notify","sample","repair","evict"])
    val missing = path(boot,["edit","activate","prune","sample","repair","evict"])
    val recovered = path(boot,["activate","prune","notify","edit","sample","repair","evict"])
    early.accepted and early.correct and not(early.notified) and
      // Omitting the eviction-time root comparison accepts this stale pair.
      not(raced.accepted) and not(raced.correct) and raced.finished and
      raced.draft==early.draft and raced.doc==early.doc and raced.notified==early.notified and
      silent.accepted and not(silent.notified) and silent.draft.writes==1 and
      reversed.accepted and reversed.correct and not(lateDoc.accepted) and
      not(noBase.accepted) and not(missing.accepted) and recovered.accepted
  })
  run lineageAndDuplicateTest = assert({
    val first = replay(boot,8,e8)
    val second = replay(first,89,e89)
    replay(first,8,e8)==first and replay(first,8,absent)==first and
      first.direct==cold(8,2) and second.direct==cold(89,2) and second.writes==2 and
      replay(boot,8,e9)==unknown and replay(boot,89,e89)==unknown and
      replay(boot,8,{...e8,peer:9})==unknown and replay(unknown,8,e8)==unknown
  })
  // Mutation: executing the timeout from an independent actor-local flag
  // before publishing its registry descriptor bypasses even the final check.
  run unsealedActivationCounterexampleTest = assert({
    val owner = path(boot,["edit","sample","repair","evict"])
    val executing = cold(8,2)
    owner.accepted and not(owner.notified) and owner.draft.root==owner.live and
      executing.contains(8) and not(shown(owner.draft,owner.doc).contains(8))
  })
}
