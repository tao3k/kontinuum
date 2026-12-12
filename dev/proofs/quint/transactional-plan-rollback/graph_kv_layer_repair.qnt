// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
module graph_kv_layer_repair {
  // Eight fixed absolute positions. The reference materializes every row.
  pure val pos = 0.to(7)
  pure val layers = [0,1,2,3]
  pure val none = -999999
  type Row = int -> int
  type Image = { h:Row, tables:List[Row] }
  pure def input(edit:int):Row = pos.mapBy(i => if (i==edit) 19+i else 2+i)
  pure def project(l:int,i:int,v:int):int = 2*v + i + l
  pure def attend(i:int,v:int,table:Row,back:int):int =
    3*v + pos.filter(j => j<=i and i<=j+back).fold(0,(acc,j) => acc+table.get(j))

  pure def cold(edit:int,backs:List[int]):List[Image] =
    layers.foldl([{h:input(edit),tables:[]}], (hist,l) => {
      val prev = hist.nth(l)
      val table = pos.mapBy(i => project(l,i,prev.h.get(i)))
      hist.append({h:pos.mapBy(i => attend(i,prev.h.get(i),table,backs.nth(l))),
                   tables:prev.tables.append(table)})
    })

  // A cone is derived from operator read edges, independently of the formula
  // edit <= i <= edit + sum(lookbacks) used by the Lean interval planner.
  pure def cones(edit:int,backs:List[int]):List[Set[int]] =
    layers.foldl([Set(edit)],(acc,l) => acc.append(pos.filter(i =>
      acc.nth(l).exists(j => j<=i and i<=j+backs.nth(l)))))

  type Work = { h:Row, tables:List[Row], hRows:int, kvRows:int, hits:int }
  pure def repair(edit:int,backs:List[int],declared:List[int],cut:int,omitQuery:bool,staleH:bool):Work = {
    val donor = cold(-1,backs)
    val dirty = cones(edit,declared)
    // Entry l holds the rows this layer must compute; reads at a clean
    // checkpoint and untargeted rows do not execute its attention block.
    val masks = [3,2,1,0].foldl({need:Set(7),evals:[],reads:[]}, (m,l) => {
      val read = if (cut==l+1) m.need.filter(i => staleH or not(dirty.nth(l+1).contains(i))) else Set()
      val eval = m.need.exclude(read)
      {need:(if (omitQuery) Set() else eval).union(dirty.nth(l)),
       evals:[eval].concat(m.evals),reads:[read].concat(m.reads)}
    })
    val start = {h:pos.mapBy(i => if (masks.need.contains(i)) input(edit).get(i) else none),
                 tables:[],hRows:0,kvRows:0,hits:0}
    layers.foldl(start,(s,l) => {
      val bad = dirty.nth(l)
      val table = pos.mapBy(i => if (bad.contains(i)) project(l,i,s.h.get(i))
                                  else donor.nth(l+1).tables.nth(l).get(i))
      val eval = masks.evals.nth(l)
      val read = masks.reads.nth(l)
      val h = pos.mapBy(i => if (eval.contains(i)) attend(i,s.h.get(i),table,backs.nth(l))
                             else if (read.contains(i)) donor.nth(l+1).h.get(i) else none)
      {h:h,tables:s.tables.append(table),hRows:s.hRows+eval.size(),
       kvRows:s.kvRows+bad.size(),hits:s.hits+read.size()}
    })
  }
  pure def agrees(a:Work,b:Image):bool = a.h.get(7)==b.h.get(7) and a.tables==b.tables
  pure val profiles = Set([0,0,0,0],[1,1,1,1],[2,2,2,2],[7,7,7,7],
                          [1,7,0,2],[0,1,2,7],[7,0,0,0])
  run fullImageTest = assert(profiles.forall(bs => pos.forall(p =>
    0.to(4).forall(c => agrees(repair(p,bs,bs,c,false,false),cold(p,bs).nth(4))))))
  // Compare actual scheduled row sets with independently calculated costs.
  run chargedRowsTest = assert(Set(0,1,2,7).forall(b => pos.forall(p => {
    val bs = [b,b,b,b]
    val r = 8-p
    val u = if (2+3*b<r) 2+3*b else r
    0.to(3).forall(c => {
      val w = repair(p,bs,bs,c,false,false)
      val atCut = if (1+c*b<r) 1+c*b else r
      val hits = if (c==0) 0 else u-atCut
      val kv = layers.foldl(0,(a,l) => a+(if (1+l*b<r) 1+l*b else r))
      w.kvRows==kv and w.hits==hits and w.hRows==3*u+1-c*hits
    })
  })))
  run finalRowOnlyTest = assert(profiles.forall(bs => pos.forall(p => {
    val w = repair(p,bs,bs,4,false,false)
    val base = repair(p,bs,bs,0,false,false)
    val miss = cones(p,bs).nth(4).contains(7)
    w.kvRows==base.kvRows and w.hits==(if (miss) 0 else 1) and
      base.hRows-w.hRows==(if (miss) 0 else 4)
  })))
  run missingQueryTest = assert({
    val bs = [1,1,1,1]
    not(agrees(repair(0,bs,bs,0,true,false),cold(0,bs).nth(4)))
  })
  run globalAsLocalTest = assert({
    val bs = [0,7,0,0]
    val x = repair(0,bs,[0,1,0,0],0,false,false)
    x.tables.nth(1)==cold(0,bs).nth(4).tables.nth(1) and
      x.tables.nth(2)!=cold(0,bs).nth(4).tables.nth(2)
  })
  run dirtyCheckpointTest = assert({
    val bs = [2,2,2,2]
    not(agrees(repair(3,bs,bs,2,false,true),cold(3,bs).nth(4)))
  })
}
