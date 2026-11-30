// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
module speculative_tree_budget {
  type Path = List[int]
  pure val history = [8,9,1,2,3,6,8,9,1,0,0,5,8,9]
  // Mirror Step D's bounded scan: longer suffix first, then nearest occurrence.
  pure def hits(h:Path): List[Path] =
    [6,5,4,3,2].foldl([], (seen,n) => range(0,h.length()-n).foldl(seen,(acc,i)=>{
      val at = h.length()-n-1-i
      val start = at+n
      if (h.slice(at,start)==h.slice(h.length()-n,h.length()))
        acc.append(h.slice(start,if (start+3<h.length()) start+3 else h.length()))
      else acc
    }))
  pure def byLead(paths:List[Path]): List[Path] =
    paths.foldl([], (seen,p) => if (seen.indices().exists(i=>seen[i][0]==p[0])) seen else seen.append(p))
  pure val left = [1,0,0,7]
  pure val right = [1,2,3,7]
  pure val worlds = Set(left,right)
  pure def need(target:Path,n:int): Set[Path] = range(0,n).foldl(Set(),(s,i)=>s.union(Set(target.slice(0,i))))
  pure def cover(n:int): Set[Path] = worlds.fold(Set(),(s,w)=>s.union(need(w,n)))
  // Freeze rows before observing the target. Siblings have private outcomes;
  // a reachable row alone tells the actor which child may be read next.
  pure def predicted(path:Path,truth:Path): int =
    if (path==truth.slice(0,path.length()) and path.length()<truth.length()) truth[path.length()] else 91
  pure def retire(ticket: Set[Path],truth:Path): Path = {
    val rows = ticket.mapBy(p=>predicted(p,truth))
    range(0,4).foldl([], (accepted,_) => if (rows.keys().contains(accepted)) accepted.append(rows.get(accepted)) else accepted)
  }
  pure val first = need(left,4)
  pure val balanced = cover(3)
  pure def cutRows(near:int,far:int): Set[Path] = need(left,near).union(need(right,far))
  // The observed grammar transition opens the tool wait on the near route.
  // A single-realization ticket can contain extra rows after this boundary.
  pure def throughTool(ticket:Set[Path],truth:Path,near:int): Path =
    range(0,4).foldl([], (out,_)=>{
      val atTool=out.length()>=near and out.length()>=2 and out.slice(0,2)==[1,0]
      if (atTool or not(ticket.contains(out))) out else out.append(predicted(out,truth))
    })
  run treeConsumerCutTest = {
    val tickets=cover(4).powerset()
    val middle=cutRows(3,4)
    val chain=need(right,4)
    assert(and {
      tuples(0.to(4),0.to(4)).forall(pair=>{
        val (a,b)=pair
        val rows=cutRows(a,b)
        tickets.forall(t=>(retire(t,left).length()>=a and retire(t,right).length()>=b)==rows.subseteq(t)) and
          tickets.forall(t=>not(rows.subseteq(t)) or t.size()>=rows.size())
      }),
      cutRows(2,4)==chain and chain.size()==4 and middle.size()==5 and cutRows(4,4).size()==6,
      throughTool(first,right,3).length()==2 and throughTool(chain,left,3).length()==2 and
        throughTool(balanced,right,3).length()==3,
      throughTool(middle,left,3)==[1,0,0] and throughTool(middle,right,3)==right and
        throughTool(cover(4),left,2)==[1,0] and throughTool(middle,[5,0,0,7],3)==[5],
      not(tickets.exists(t=>t.size()<=4 and middle.subseteq(t))),
    })
  }
  run treeSourceOrderTest = assert(and {
    hits(history)==[[1,0,0],[1,2,3]], byLead(hits(history))==[[1,0,0]],
    first.size()==4,balanced.size()==4,
    retire(first,left)==left,retire(first,right)==[1,2],
    retire(balanced,left)==[1,0,0],retire(balanced,right)==[1,2,3],
    retire(balanced,[5,0,0,7])==[5],
    retire(cover(4),right)==right, cover(4).size()==6,
    // Three left requests for every right request reverse the aggregate result.
    3*retire(first,left).length()+retire(first,right).length()==14,
    3*retire(balanced,left).length()+retire(balanced,right).length()==12,
    retire(first,left).length()+3*retire(first,right).length()==10,
  })
  run treeAllTicketsTest = {
    val plans = cover(4).powerset()
    val price = [0,1,2,4,6]
    assert(and {
      plans.size()==64,
      0.to(4).forall(n=>and {
        cover(n).size()==price[n],
        plans.forall(t=>worlds.forall(w=>retire(t,w).length()>=n)==cover(n).subseteq(t)),
        0.to(6).forall(cap=>plans.exists(t=>t.size()<=cap and
          worlds.forall(w=>retire(t,w).length()>=n))==(cap>=price[n])),
      }),
      plans.forall(t=>worlds.forall(w=>retire(t,w)==w.slice(0,retire(t,w).length()))),
    })
  }
  // An unrestricted next ID can miss every drafted edge, even with the full
  // tree resident. Enumerate independent targets outside the priced family.
  run treeUnknownFutureTest = {
    val alphabet = Set(0,1,2,3)
    val targets = 1.to(4).fold(Set([]),(paths,_)=>paths.fold(Set(),(acc,p)=>
      acc.union(alphabet.map(id=>p.append(id)))))
    val plans = cover(4).powerset()
    assert(and {
      targets.size()==256,
      plans.forall(t=>targets.forall(w=>{
        val output = retire(t,w)
        output==w.slice(0,output.length()) and
          (output.length()>0)==t.contains([]) and
          (output.length()==4 or not(t.contains(output)))
      })),
      targets.exists(w=>retire(cover(4),w).length()==1),
    })
  }

}
