// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
module home_entry_read {
  import taken_one_shot as K from "./taken_one_shot"
  import timer_kv_first_read as R from "./timer_kv_first_read"
  import srfi226_lockfree_oneshot_fanout as O from "./srfi226_lockfree_oneshot_fanout"

  type Key={gen:int,cell:int,rev:int,pc:int,fx:int,root:int,page:int,offset:int}
  pure def key(g:int):Key={gen:g,cell:70+g,rev:3,pc:8,fx:0,root:8,page:2,offset:1+2}
  // Phase 0 sealed, 1 pending, 2 Completion posted, 3 accepted/issued,
  // 4 physical read completed but receipt private, 5 result available.
  type S={native:K::S,installed:bool,phase:int,entries:int,issues:int,physical:int,pin:int,value:int}
  pure def boot(g:int):S={native:K::start(g),installed:false,phase:0,entries:0,issues:0,physical:0,pin:0,value:-1}
  pure def descriptor(s:S):Key=key(s.native.z.h.gen)
  pure def used(s:S):bool=K::cellState(s.native)==O::STATE_CONSUMED
  pure def core(s:S):R::S=s.native.z.h.core
  pure def putCore(s:S,c:R::S):S={
    val n=s.native
    {...s,native:{...n,z:{...n.z,h:{...n.z.h,core:c}}}}
  }
  pure def word(g:int,k:Key):int=g*100+k.page*10+k.offset
  pure def install(s:S,completeImage:bool,joinOnly:bool):S=
    if(not(used(s)) and completeImage and joinOnly) {...s,installed:true} else s
  pure def service(s:S,k:Key,e:str):S={
    if(k!=descriptor(s)) s
    else if(e=="install") install(s,true,true)
    else if(e=="consumeA" and s.installed) {...s,native:K::drive(s.native,1,["probe","attempt"])}
    else if(e=="landA") {...s,native:K::enter(s.native,1)}
    else if((e=="joinB" or (e=="joinA" and s.native.z.invoked==1)) and
      used(s) and s.installed and s.phase==0) {...s,phase:1,entries:s.entries+1}
    else if(e=="post" and s.phase==1) {...putCore(s,R::step(core(s),"post")),phase:2}
    else if(Set("publish","refill","lease").contains(e)) putCore(s,R::step(core(s),e))
    else if(e=="admit" and s.phase==2 and R::paths(core(s))==k.root and R::mayRead(core(s),true))
      {...s,phase:3,issues:s.issues+1,pin:core(s).lease}
    else if(e=="deviceRead" and s.phase==3 and core(s).backing==s.pin)
      {...putCore(s,R::step(core(s),"read")),phase:4,physical:s.physical+1,value:word(s.pin,k)}
    else if(e=="ack" and s.phase==4) {...s,phase:5}
    else s
  }
  pure def runOps(s:S,es:List[str]):S=es.foldl(s,(v,e)=>service(v,descriptor(v),e))
  pure val ops=Set("install","consumeA","landA","joinA","joinB","post","publish","refill",
                   "lease","admit","deviceRead","ack")
  pure def expand(ss:Set[S]):Set[S]=ss.map(s=>ops.map(e=>service(s,descriptor(s),e))).flatten()
  pure val reachable=1.to(16).fold(Set(boot(9)),(ss,_)=>expand(ss))
  // This suffix never schedules A. The publication, backing and backend
  // services it names have to progress independently of A.
  pure val rescue=["joinB","post","publish","refill","lease","admit","deviceRead","ack"]
  pure def publicTicket(s:S):int=if(s.phase==3 or s.phase==4) s.pin else 0
  run allEntryCutsTest=assert(expand(reachable)==reachable and reachable.forall(s=>
    (not(used(s)) or s.installed) and (s.phase==0 or used(s)) and
    s.entries==(if(s.phase>=1) 1 else 0) and s.issues==(if(s.phase>=3) 1 else 0) and
    s.physical==(if(s.phase>=4) 1 else 0) and s.physical==core(s).reads and
    (s.phase<3 or (core(s).completion==1 and R::paths(core(s))==descriptor(s).root and
      s.pin>0 and s.pin==core(s).lease and s.pin==core(s).backing)) and
    (s.phase<4 or s.value==word(s.pin,descriptor(s))) and
    (not(used(s)) or (runOps(s,rescue).phase==5 and runOps(s,rescue).physical==1))))

  run pausedWinnerAndLateLandingTest=assert({
    val cut=runOps(boot(9),["install","consumeA"])
    val waiting=runOps(cut,["joinB","post","admit","deviceRead"])
    val issued=runOps(waiting,["publish","refill","lease","admit"])
    val noAck=runOps(issued,["landA","joinA","admit","deviceRead"])
    val done=runOps(noAck,["joinB","joinA","admit","deviceRead","ack"])
    val withoutA=runOps(cut,rescue)
    val aFirst=runOps(cut,["landA","joinA","joinB"])
    cut.native.winner==1 and used(cut) and cut.native.z.invoked==0 and
      core(waiting).decision==2 and waiting.issues==0 and issued.pin==2 and issued.physical==0 and
      noAck.physical==1 and done.entries==1 and done.issues==1 and done.value==223 and
      withoutA.native.z.invoked==0 and withoutA.phase==5 and withoutA.physical==1 and
      runOps(withoutA,["landA","joinA","deviceRead"]).physical==1 and
      done.native.z.invoked==1 and aFirst.entries==1 and runOps(aFirst,rescue).physical==1
  })
  run wrongEntryAndLateInstallTest=assert({
    val cut=runOps(boot(9),["install","consumeA"])
    val fresh=runOps(boot(10),["install","consumeA"])
    val k=descriptor(cut)
    val absent={...cut,installed:false}
    val posted=runOps(cut,["joinB","post","publish","refill","lease"])
    val stalePage=putCore(posted,{...core(posted),lease:1})
    service(fresh,k,"joinB")==fresh and service(cut,{...k,fx:1},"joinB")==cut and
      service(cut,{...k,rev:4},"joinB")==cut and service(cut,{...k,offset:0},"joinB")==cut and
      install(boot(9),true,false)==boot(9) and install(boot(9),false,true)==boot(9) and
      runOps(boot(9),["consumeA","joinB"]).entries==0 and
      runOps(absent,["install","joinB","post","admit"]).entries==0 and
      core(stalePage).backing==2 and runOps(stalePage,["admit","deviceRead"]).physical==0
  })
  run bypassAndLostReceiptControlsTest=assert({
    val issued=runOps(boot(9),["install","consumeA","joinB","post","publish","refill","lease","admit"])
    val read=runOps(issued,["deviceRead"])
    // Mutant reissues a previously executed command on absent ACK.
    val replayed=runOps({...read,phase:3},["deviceRead"])
    // Mutant native landing bypasses the owner and executes the old inline load.
    val landed=runOps(read,["landA"])
    val bypass={...landed,physical:landed.physical+(if(landed.native.z.invoked==1) 1 else 0)}
    publicTicket(issued)==publicTicket(read) and issued.physical==0 and read.physical==1 and
      runOps(read,["admit","deviceRead"]).physical==1 and replayed.physical==2 and bypass.physical==2
  })
}
