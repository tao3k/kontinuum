// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
module org_context_demand_buffer {
  // One Org corpus, the MODE property on one structurally selected element.
  // Integers represent collision-checked identities within the fixture.
  type Cut = { corpus:int, rev:int, mode:int, note:int, domain:int,
               allowed:Set[int], position:int }
  type Key = { corpus:int, domain:int, mode:int, position:int }
  type Ticket = { gen:int, key:Key }
  type Reader = { id:int, peer:int, corpus:int, rev:int, domain:int }
  type Cell = { key:Key, value:int }
  type State = { c:Cut, wait:Set[Reader], ready:List[Cell], flight:List[Ticket],
                 serial:int, builds:int, deliveries:Set[Reader] }
  pure val base = {corpus:1,rev:1,mode:10,note:0,domain:4,allowed:0.to(63),position:9}
  pure def key(c:Cut):Key = {corpus:c.corpus,domain:c.domain,mode:c.mode,position:c.position}
  pure def value(k:Key):int = 7*k.mode+k.position
  pure def ref(c:Cut):int = 7*c.mode+c.position
  pure def start(c:Cut):State =
    {c:c,wait:Set(),ready:[],flight:[],serial:0,builds:0,deliveries:Set()}
  pure def reader(c:Cut,i:int,peer:int):Reader =
    {id:i,peer:peer,corpus:c.corpus,rev:c.rev,domain:c.domain}
  pure def allowed(c:Cut,r:Reader):bool =
    c.corpus==r.corpus and c.rev==r.rev and c.domain==r.domain and c.allowed.contains(r.peer)
  pure def eligible(s:State):Set[Reader] = s.wait.filter(r => allowed(s.c,r))
  pure def readyFor(s:State,k:Key):bool = s.ready.length()==1 and s.ready[0].key==k
  pure def request(s:State,r:Reader):State = s.with("wait",s.wait.union(Set(r)))
  pure def cancel(s:State,r:Reader):State = s.with("wait",s.wait.exclude(Set(r)))
  pure def publish(s:State,c:Cut):State = s.with("c",c)
  pure def service(s:State):State = {
    val k = key(s.c)
    if (eligible(s).size()==0 or readyFor(s,k) or s.flight!=[]) s
    else { ...s, serial:s.serial+1, builds:s.builds+1, flight:[{gen:s.serial+1,key:k}] }
  }
  // One original flight owns its storage until retirement. Ready holds one
  // completed value and can be evicted independently under the capacity policy.
  pure def finish(s:State,t:Ticket):State =
    if (s.flight!=[t]) s else {...s,flight:[],ready:[{key:t.key,value:value(t.key)}]}
  pure def adopt(s:State,r:Reader):State =
    if (s.wait.contains(r) and allowed(s.c,r) and readyFor(s,key(s.c)))
    {...s,wait:s.wait.exclude(Set(r)),deliveries:s.deliveries.union(Set(r))} else s
  pure def complete(s:State):State = if (s.flight==[]) s else finish(s,s.flight[0])
  pure def evict(s:State):State = s.with("ready",[])
  pure def group(c:Cut,peers:int):Set[Reader] =
    0.to(63).map(i => reader(c,i,i%peers))
  pure def cycle(s:State,peers:int):State = {
    val rs = group(s.c,peers)
    val collected = rs.fold(s,(acc,r) => service(request(acc,r)))
    val done = complete(collected)
    rs.fold(done,(acc,r) => adopt(acc,r))
  }
  run sameCorpusTest = assert(1.to(64).forall(n => {
    val s = cycle(start(base),n)
    s.builds==1 and s.deliveries.size()==64 and s.ready[0].value==ref(base)
      and s.wait.size()==0 and s.c==base
  }))

  pure val edited = {...base,rev:2,mode:20}
  pure val restored = {...base,rev:3,note:7}
  run quietBurstTest = assert({
    val first = cycle(start(base),1)
    val middle = service(publish(first,edited))
    val last = cycle(publish(middle,restored),64)
    val observed = cycle(publish(first,edited),2)
    val back = cycle(publish(observed,restored),2)
    val lost = cycle(publish(evict(middle),restored),1)
    middle.builds==1 and last.builds==1 and back.builds==3 and lost.builds==2
      and last.ready[0].value==ref(restored)
  })
  run distinctViewTest = assert({
    val s = cycle(start(base),4)
    val secret = {...restored,domain:8}
    val refused = service(request(publish(s,secret),reader(restored,100,0)))
    val fresh = cycle(publish(s,secret),1)
    val moved = cycle(publish(s,{...restored,position:11}),1)
    val foreign = cycle(publish(s,{...restored,corpus:2}),1)
    val stale = reader(base,101,0)
    val parked = adopt(request(publish(s,restored),stale),stale)
    refused.builds==1 and fresh.builds==2 and moved.builds==2 and foreign.builds==2
      and not(parked.deliveries.contains(stale))
  })
  run retiringTicketTest = assert({
    val a = reader(base,70,0)
    val b = reader(base,71,1)
    val launched = service(request(request(start(base),a),b))
    val t = launched.flight[0]
    val alone = cancel(launched,a)
    val denied = {...base,rev:2,allowed:Set(0)}
    val owner = publish(alone,denied)
    val completed = finish(owner,t)
    val refused = adopt(completed,b)
    val again = reader(denied,72,0)
    val ok = adopt(request(refused,again),again)
    val newReq = reader(edited,73,0)
    val nextFlight = service(request(publish(ok,edited),newReq))
    val late = finish(nextFlight,t)
    val end = adopt(complete(late),newReq)
    service(launched)==launched and alone.flight==[t] and owner.flight==[t]
      and cancel(cancel(launched,a),a)==alone
      and adopt(finish(alone,t),a).deliveries==Set()
      and adopt(finish(alone,t),b).deliveries==Set(b)
      and refused.deliveries==Set() and ok.deliveries==Set(again)
      and late==nextFlight and end.deliveries==Set(again,newReq) and end.builds==2
      and end.ready[0].value==ref(edited)
  })
  run sameKeyOldTicketTest = assert({
    val r = reader(base,71,1)
    val first = service(request(start(base),r))
    val old = first.flight[0]
    val waiting = evict(adopt(finish(first,old),r))
    val nextRead = reader(restored,72,2)
    val second = service(request(publish(waiting,restored),nextRead))
    val late = finish(second,old)
    old.key==second.flight[0].key and old.gen!=second.flight[0].gen and late==second
      and adopt(complete(late),nextRead).deliveries==Set(r,nextRead)
  })
  run revokedAtUseTest = assert({
    val old = cycle(start(base),1)
    val denied = {...restored,allowed:Set(0)}
    val r = reader(denied,72,1)
    val s = request(publish(old,denied),r)
    not(adopt(s,r).deliveries.contains(r)) and service(s)==s
  })

  pure def budget(build:int,qs:List[int],returns:bool):int = {
    val end = qs.foldl({held:true,paid:0},(s,q) =>
      if (not(s.held)) s else if (s.paid+q < build) s.with("paid",s.paid+q)
      else s.with("held",false))
    end.paid + (if (returns and not(end.held)) build else 0)
  }
  // Hindsight oracle chooses each physical eviction boundary independently.
  pure def oracle(build:int,qs:List[int]):int =
    0.to(qs.length()).fold(build+qs.foldl(0,(v,q) => v+q),(best,i) => {
      val rent = qs.slice(0,i).foldl(0,(v,q) => v+q)
      val paid = rent + (if (i<qs.length()) build else 0)
      if (paid<best) paid else best
    })
  run onlineBufferTest = assert(1.to(8).forall(b =>
    0.to(4).forall(x => 0.to(4).forall(y => 0.to(4).forall(z => {
      val qs = [x,y,z]
      budget(b,qs,true)<=2*oracle(b,qs) and budget(b,qs,false)<b
    })))))
  run pressureTest = assert({
    // Only one completed regional buffer. Serving the middle key occupies
    // it even if the isolated, zero-rent policy would keep the first key.
    val first = cycle(start(base),1)
    val middle = cycle(publish(first,edited),1)
    val end = cycle(publish(middle,restored),1)
    oracle(8,[0,0])==0 and budget(8,[0,0],true)==0 and end.builds-middle.builds==1
  })
  run gapBoundaryTest = assert({
    val qs = [2,2,1,4]
    budget(8,qs,true)==13 and oracle(8,qs)==8 and budget(8,qs,false)==5
      and budget(8,[7,1],true)==15 and budget(8,[2,2],true)==4
  })
}
