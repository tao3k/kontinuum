// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
module ascent_parent_rank {
  type Edge = (int,int)
  pure val ids = Set(0,1,2)
  pure val universe = ids.tuples(ids)
  pure def descend(es:Set[Edge]):bool = es.forall(e=>e._2 < e._1)
  pure def reach(es:Set[Edge]):Set[Edge] =
    ids.fold(es,(seen,_)=>seen.union(universe.filter(p=>
      es.exists(e=>e._1==p._1 and seen.contains((e._2,p._2))))))

  // Distinct IDB rows, with duplicate input occurrence counts carried separately.
  type Input={parent:Set[Edge],dep:Set[Edge],sup:Set[Edge],mut:Set[int],view:Set[int],
              eligibleMeta:Set[int],spines:Set[(int,int)],sourceCount:int}
  type Rest = {invalid:Set[int],pics:Set[int],dead:Set[int],peers:Set[int],coupled:Set[int]}
  type Report = {ok:bool,cycle:Set[int],invalid:Set[int],pics:Set[int],dead:Set[int],peers:Set[int],facts:int}
  pure def residual(w:Input):Rest = {
    val links=w.dep.union(w.sup)
    val inv=ids.fold(w.mut,(s,_)=>s.union(ids.filter(n=>links.exists(e=>e._1==n and s.contains(e._2)))))
    val coupled=ids.filter(n=>links.exists(e=>e._1==n or e._2==n))
    val pic=w.view.intersect(w.eligibleMeta).exclude(coupled.union(inv))
    val dead=w.view.filter(n=>w.sup.exists(e=>e._2==n and w.view.contains(e._1)))
    val peers=w.spines.filter(p=>p._1>1 and p._2>0 and w.spines.contains((1,p._2))).map(p=>p._1)
    {invalid:inv, pics:pic, dead:dead, peers:peers, coupled:coupled}
  }
  pure def eval(w:Input,anc:Set[Edge],lim:int):Report = {
    val r=residual(w)
    val cycle=ids.filter(x=>anc.contains((x,x)))
    val count=anc.size()+cycle.size()+r.invalid.size()+r.pics.size()+r.dead.size()+r.peers.size()+r.coupled.size()
    {ok:w.sourceCount<=2048 and count<=lim and w.sourceCount+count<=65536,
      cycle:cycle, invalid:r.invalid, pics:r.pics, dead:r.dead, peers:r.peers, facts:w.sourceCount}
  }
  pure def ordinary(w:Input,lim:int):Report = eval(w,reach(w.parent),lim)
  pure def pairCap(u:int,c:int,p:int):int = {
    val triangular=u*(u-1)/2
    if(triangular<c*p) triangular else c*p
  }
  pure def boundFor(es:Set[Edge]):int = {
    val children=es.map(e=>e._1)
    val parents=es.map(e=>e._2)
    if(children.intersect(parents).size()==0) es.size()
    else pairCap(children.union(parents).size(),children.size(),parents.size())
  }
  pure def maySkip(w:Input,qualified:bool,lim:int):bool = {
    val r=residual(w)
    val upper=boundFor(w.parent)+r.invalid.size()+r.pics.size()+r.dead.size()+r.peers.size()+r.coupled.size()
    qualified and w.sourceCount<=2048 and upper<=lim and w.sourceCount+upper<=65536
  }
  pure def optimized(w:Input,cert:bool,lim:int):Report =
    if(maySkip(w,cert and descend(w.parent),lim)) eval(w,Set(),lim) else ordinary(w,lim)
  pure def fixture(p:Set[Edge]):Input =
    {parent:p,dep:Set((1,0)),sup:Set((2,1)),mut:Set(0),view:ids,eligibleMeta:Set(1,2),
     spines:Set((1,4),(2,4),(3,8)),sourceCount:3+p.size()+2+1+3+3}
  run allGraphsTest=assert(universe.powerset().size()==512 and universe.powerset().forall(es=>{
    val w=fixture(es)
    val moved={...w,mut:Set(2),spines:Set((1,4),(2,8),(3,4))}
    optimized(w,descend(es),16384)==ordinary(w,16384) and
      optimized(moved,descend(es),16384)==ordinary(moved,16384)
  }))
  run editTest=assert(universe.powerset().filter(es=>descend(es)).forall(old=>universe.forall(e=>{
    val drop=old.exclude(Set(e))
    val add=old.union(Set(e))
    descend(drop) and optimized(fixture(add),descend(Set(e)),16384)==ordinary(fixture(add),16384)
  })))
  run controlsTest=assert({
    val withIsland=fixture(Set((1,0),(2,2)))
    val chain=fixture(Set((2,1),(1,0)))
    val lim=8
    not(descend(withIsland.parent)) and ordinary(withIsland,16384).cycle==Set(2) and
      eval(withIsland,Set(),16384)!=ordinary(withIsland,16384) and
      not(maySkip(chain,true,lim)) and not(ordinary(chain,lim).ok) and
      eval(chain,Set(),lim).ok and optimized(chain,true,lim)==ordinary(chain,lim) and
      reach(chain.parent).size()==3 and not(maySkip({...chain,sourceCount:2049},true,16384))
  })

  // Immutable parent-root identity. Publish applies the fact change and the
  // column-degree delta together. Duplicate edits leave the root untouched.
  type Root={scope:int,epoch:int,edges:Set[Edge],outDeg:int->int,inDeg:int->int,bad:int,
             children:int,parents:int,endpoints:int,edgeCount:int}
  pure def present(n:int):int = if(n>0) 1 else 0
  pure def initial(es:Set[Edge]):Root =
    {scope:1,epoch:0,edges:es,outDeg:ids.mapBy(n=>es.filter(e=>e._1==n).size()),
     inDeg:ids.mapBy(n=>es.filter(e=>e._2==n).size()),bad:es.filter(e=>e._2>=e._1).size(),
     children:es.map(e=>e._1).size(),parents:es.map(e=>e._2).size(),
     endpoints:es.map(e=>e._1).union(es.map(e=>e._2)).size(),edgeCount:es.size()}
  pure def publish(s:Root,e:Edge,add:bool):Root =
    if(add==s.edges.contains(e)) s else {
      val d=if(add) 1 else -1
      val out= s.outDeg.get(e._1)
      val incoming=s.inDeg.get(e._2)
      val ends=Set(e._1,e._2).fold(s.endpoints,(n,x)=>{
        val before=s.outDeg.get(x)+s.inDeg.get(x)
        val after=before+(if(x==e._1) d else 0)+(if(x==e._2) d else 0)
        n+present(after)-present(before)
      })
      {...s,epoch:s.epoch+1,edges:if(add) s.edges.union(Set(e)) else s.edges.exclude(Set(e)),
        children:s.children+present(out+d)-present(out),
        parents:s.parents+present(incoming+d)-present(incoming),endpoints:ends,edgeCount:s.edgeCount+d,
        bad:s.bad+(if(e._2>=e._1) d else 0),outDeg:s.outDeg.set(e._1,s.outDeg.get(e._1)+d),
        inDeg:s.inDeg.set(e._2,s.inDeg.get(e._2)+d)}
    }
  pure def rootCap(s:Root):int = if(s.children+s.parents==s.endpoints) s.edgeCount
    else pairCap(s.endpoints,s.children,s.parents)
  type Stamp=(int,int)
  pure def stamp(s:Root):Stamp=(s.scope,s.epoch)
  pure def commit(owner:Root,expected:Stamp,e:Edge,add:bool):Root =
    if(stamp(owner)==expected) publish(owner,e,add) else owner
  // A sample carries only an expected key. Only the owner of the pinned
  // input root supplies parent facts AND statistics at admission.
  pure def indexed(request:Input,owner:Root,expected:Stamp,lim:int):Report = {
    val w={...request,parent:owner.edges}
    val r=residual(w)
    val upper=rootCap(owner)+r.invalid.size()+r.pics.size()+r.dead.size()+r.peers.size()+r.coupled.size()
    if(stamp(owner)==expected and owner.bad==0 and
       w.sourceCount<=2048 and upper<=lim and w.sourceCount+upper<=65536)
      eval(w,Set(),lim) else ordinary(w,lim)
  }
  run publicationTest=assert(universe.powerset().forall(es=>universe.forall(e=>{
    val old=initial(es)
    val fresh=publish(old,e,not(es.contains(e)))
    val oracle=initial(fresh.edges)
    fresh=={...oracle,epoch:fresh.epoch} and
      rootCap(fresh)==boundFor(fresh.edges) and
      (fresh.bad!=0 or reach(fresh.edges).size()<=rootCap(fresh)) and
      publish(fresh,e,not(es.contains(e)))==fresh
  })))
  run tightBudgetTest=assert(universe.powerset().forall(es=>{
    val w=fixture(es)
    val root=initial(es)
    val r=residual(w)
    val total=reach(es).size()+r.invalid.size()+r.pics.size()+r.dead.size()+r.peers.size()+r.coupled.size()
    Set(total-1,total,total+1).forall(lim=>indexed(w,root,stamp(root),lim)==ordinary(w,lim))
  }))
  run stalePublicationTest=assert({
    val old=initial(Set((2,1),(1,0),(2,0)))
    val fresh=publish(publish(old,(2,1),false),(0,1),true)
    val w=fixture(fresh.edges)
    val foreign={...old,scope:8,epoch:fresh.epoch}
    val ref=ordinary(w,16384)
    val dup={...w,sourceCount:w.sourceCount+1}
    rootCap(old)==rootCap(fresh) and ref.cycle==Set(0,1) and
      indexed(w,fresh,stamp(old),16384)==ref and indexed(w,fresh,stamp(foreign),16384)==ref and
      commit(fresh,stamp(old),(0,1),false)==fresh and
      indexed(w,fresh,stamp({...old,epoch:fresh.epoch}),16384)==ref and
      eval(w,Set(),16384)!=ref and indexed(dup,fresh,stamp(old),16384).facts==ref.facts+1 and
      pairCap(512,511,1)==511 and pairCap(181,180,180)==16290 and pairCap(182,181,181)==16471 and
      reach(Set((2,1),(1,0))).size()==3
  })
  run noMiddleTest=assert({
    val matching=range(0,256).foldl(Set(),(es,i)=>es.union(Set((2*i+1,2*i))))
    val path=Set((2,1),(1,0))
    descend(matching) and boundFor(matching)==256 and pairCap(512,256,256)==65536 and
      boundFor(path)==3 and path.size()==2 and reach(path).size()==3 and
      universe.powerset().forall(es=>
        es.map(e=>e._1).intersect(es.map(e=>e._2)).size()!=0 or reach(es)==es)
  })
}
