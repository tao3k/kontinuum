# SPDX-FileCopyrightText: 2026 tao3k team and Contributors
# SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
"""Replay independent faults against the compiler and actor model assertions."""

import os
from pathlib import Path
from shutil import copytree
from subprocess import PIPE, STDOUT, run
from tempfile import TemporaryDirectory
from argparse import ArgumentParser


MODELS = Path(__file__).resolve().parent / "async-metal-pipeline"
MODEL = "shared_syntax_mask.qnt"

# Each original expression identifies the one transition changed in a run.
FAULTS = [
    ("syntaxOrderTest", "val mask=residual(k,s.table)", "val mask=s.table.post.keys()"),
    ("syntaxSemanticTest", "if (k.ctx.grammar==8) k.ctx.facts else 0", "0"),
    ("syntaxSubscriptionTest", "s.subs.get(id)!=sub) s else {",
     "s.subs.get(id).ticket!=sub.ticket) s else {"),
    ("syntaxGenerationTest", "or s.ticket!=t) s else {...s,phase:Published",
     "or s.ticket.slot!=t.slot) s else {...s,phase:Published"),
    ("syntaxGenerationTest", "else if (s.worker) Draining else Empty", "else Empty"),
    ("syntaxDeadlineTest", "N::readable(ring) or t%8==2", "N::readable(ring)"),
    ("syntaxOrderTest", "{...s,phase:Published,table:table(t.syntax)}",
     "{...s,phase:Published,worker:false,table:table(t.syntax)}"),
    ("syntaxBidsTest", "if (saving>setup) useful else Set()",
     "if (saving>setup) bids.indices() else Set()"),
    ("syntaxShortListTest", "| Allow(ids) => ids |", "| Allow(ids) => ids.intersect(base) |"),
    ("syntaxDeadlineTest", 's.with("phase",Draining) else s', "publish(s,t) else s"),
    ("syntaxDeadlineTest", 't+total(local.with("mask",bind))<=due', "bind>=0"),
]


SELECTED_FAULTS = [
    ("selectedStateTest", "phase(first.mem,[row(41,13,a)])",
     "phase(first.mem,[row(41,13,if (a==193) 1 else a)])"),
    ("selectedStateTest", "phase(first.mem,[row(41,13,a)])",
     "phase(phase(base,[row(41,12,0)]).mem,[row(41,13,a)])"),
    ("selectedStateTest", "attached.images[e.image],scoreChoice(second.out.head().h)",
     "attached.images[0],scoreChoice(second.out.head().h)"),
    ("selectedDictionaryTest", "valid=S::residual(k,root).intersect(preview)",
     "valid=root.post.keys().intersect(preview)"),
    ("selectedPeerBudgetTest", "cap>=3 and room>=7", "cap>=3 and room>=3"),
    ("selectedCancellationTest", "s.fifo==[] or v.submission!=callback or", "s.fifo==[] or"),
    ("selectedCancellationTest", "frame.ordinal!=2 or", ""),
    ("selectedPhaseRaceTest", "if (s.batch.rows.get(B::a).committed>=2) s.kv else []", "s.kv"),
]

PEER_FAULTS = [
    ("prefixFaultTest", "if (s.rootGpu==Success) s.first.head().heads else []", "s.first.head().heads"),
    ("prefixFaultTest", "s.pins.exclude(Set(t))", "Set()"),
    ("prefixAdmissionTest", "s.mail.head().key!=s.link or ", ""),
    ("prefixAdmissionTest", "if (not(childAccepted)) accepted", "if (false) accepted"),
    ("prefixNextCutTest", "if (s.rootOffer!=[] or s.childOffer==[]) s", "if (s.childOffer==[]) s"),
    ("prefixNextCutTest", "pages.get(52).length()<=pos/8", "pages.get(52).length()<pos/8"),
    ("prefixBorrowTest", "width<2 or saved", "width<=2 or saved"),
    ("prefixTornMailboxTest", "f.parentId!=owner.parent or ", ""),
    ("prefixReboundOwnerTest", "if (not(sameWait)) cleared else",
     'if (not(sameWait)) cleared.with("owner",D::landFirst(s.owner.batch,s.link.parent,s.rootOffer.head())) else'),
]

CALENDAR_FAULTS = [
    ("calendarOracleTest", "else j.release", "else p.end"),
    ("calendarOracleTest", "else hole.hi", "else t"),
    ("calendarDominanceTest", "left.head().end<=right.head().end", "left.head().end>=right.head().end"),
    ("calendarAdmissionTest", 'if (o.pageAt>w.get("adoptB3").hi) o.pageAt else w.get("adoptB3").hi',
     'w.get("adoptB3").hi'),
    ("calendarOwnershipTest", "not(R::eligible(r.preview.head(),B::binding(a,B::a)))", "false"),
    ("calendarExecutionTest", 'with("words",r.privateWords)', 'with("words",[])'),
    ("calendarRangeYieldTest", "s.waiting!=[k] or ", ""),
    ("calendarRangeYieldTest", "select(i=>not(k.saved.contains(i)))", "select(i=>true)"),
]

RANK_FAULTS = [
    ("rankStreamTest", "if (p._2 and t==r._2)", "if (false)"),
    ("rankStreamTest", "s:fresh(im,bytes,false)", "s:fresh(im,bytes,true)"),
    ("rankBoundaryTest", "im==k.image and ordered(im.rules)", "ordered(im.rules)"),
    ("rankBoundaryTest", "s._3.append(Special(202))", "s._3.append(Special(201))"),
    ("rankBoundaryTest", "complete:ids.length()<=cap", "complete:true"),
    ("rankPromptHandoffTest", "k!=want or ids==[]", "ids==[]"),
    ("rankPromptHandoffTest", "lcp(saved,ids.slice(0,ids.length()-1))", "lcp(saved,ids)"),
    ("rankServiceTest", "val pair=jobs[i]+jobs[j]", "val pair=jobs[i]"),
    ("rankNativeRestartTest", "check.ids==[] and check.held==k.s.held", "check.ids==[]"),
    ("rankNativeRestartTest", "k.bytes.slice(k.bytes.length()-n,k.bytes.length())", "k.bytes.slice(0,n)"),
    ("rankActorTest", "gen!=f.gen or not(f.worker)", "not(f.worker)"),
    ("rankActorTest", "if (turn%8!=2 or ", "if (N::full(f.ring) or turn%8!=2 or "),
]

PACKING_FAULTS = [
    ("lineageCohortPriceTest", "p[i]>0 and p[i]<ns[i]", "false"),
    ("lineageCohortPriceTest", "if (count>0 and count<ns[i]) blocks[i] else 0",
     "if (count>0 and count<ns[i]) 1 else 0"),
    ("lineageCohortPriceTest", "else 1000+10*i+j", "else 1000+i"),
    ("lineageCohortPriceTest", "out.put(owner,19+7*physical[slot])", "out.put(slot,19+7*physical[slot])"),
    ("lineageCohortPriceTest", "prefixSize(rows[prev.head()],rows[i])<4", "prefixSize(rows[prev.head()],rows[i])<=4"),
]

CUT_FAULTS = [
    ("cutRenewalTest", "old.depth<a.kept and old.depth<r.kept", "old.depth<=a.kept and old.depth<=r.kept"),
    ("cutRenewalTest", "old.member!=r.parent", "old.member.root!=r.parent.root"),
    ("cutWorkTest", "s._1+owners.size()", "s._1+owners.map(j=>rs[j].pages[i]).size()"),
    ("cutBoundTest", "val d=hits.foldl(a.pages.length(),least)", "val d=endpoint(rs).depth"),
    ("cutBoundTest", "q.member==r and r.domain", "q.member.root==r.root and r.domain"),
    ("cutBoundTest", "else direct(rs,d)", "else {depth:d,comparisons:0}"),
    ("cutSplitTest", "if (s>=sh) tile(row,s)", "if (s>=sh) row.length()-1"),
    ("cutSplitTest", "if (i+8>=sh) tile(row,i+8)", "if (i+8>sh) tile(row,i+8)"),
    ("cutFeedbackTest", "out.put(id,sum/r.length())", "out.put(slot,sum/r.length())"),
    ("cutFeedbackTest", 'N::nextMask(awake.with("nextScan",-1),B::b,10)', "N::nextMask(awake,B::b,10)"),
]

WINDOW_FAULTS = [
    ("windowIntervalTest", "endCost<=target(lo,due)", "endCost<=target(hi,due)"),
    ("windowIntervalTest", "G::maxTime(seal(wake,q,quote(0)),seal(wake,q,pair))", "seal(wake,q,pair)"),
    ("windowIntervalTest", "P::least(due,seal(0,q,quote(0)))", "due"),
    ("windowDispatchTest", "B::scheduledScan(stored,t)", "stored"),
    ("windowDispatchTest", "grant._2 and revalidated", "grant._2"),
    ("windowQueueBookingTest", "gpuEndAt(t,hi,quote(1)))<=otherStart", "gpuEndAt(t,hi,quote(1)))<=due"),
    ("windowQueueBookingTest", "and t>=residualAfter", ""),
    ("windowQueueBookingTest", "else 3+8*limits._1", "else 3+8*limits._2"),
    ("windowRequoteTest", "and e.deviceTicks<=cap.gpu", ""),
    ("windowRequoteTest", "B::issuePacked(qualified,[B::b],false) else first", "first else first"),
]


PLANNER_FAULTS = [
    ("plannerInverseTest", "C::target(o.lo,o.due)", "C::target(o.hi,o.due)"),
    ("plannerInverseTest", "P::least(cutoff(target,hi,other,single),cutoff(target,hi,other,pair))",
     "cutoff(target,hi,other,pair)"),
    ("plannerInverseTest", "if (d<phase+post) -1", "if (d<phase+post) 0"),
    ("plannerLeaseTest", "paid+reserved+1>7", "paid+1>7"),
    ("plannerLeaseTest", "and n.job.head().exited) n.with", ") n.with"),
    ("plannerLeaseTest", "j.audit.ok and j.audit.pending!=[]", "false"),
    ("plannerLeaseTest", "cell.head().key==k", "cell.head().key.wait==k.wait"),
    ("plannerTurnTest", "m.peek+m.guard+", "m.peek+"),
    ("plannerTurnTest", "cancel(n) else n", "n else n"),
    ("plannerRevokeTest", "and c.entries[at]==expected", ""),
]


QUEUE_EVIDENCE_FAULTS = [
    ("evidenceOriginTest", "e.issues.foldl([],(ks,i)=>ks.append(i.key))!=e.expected", "e.issues.length()!=e.expected.length()"),
    ("evidenceOriginTest", "not(e.boundThroughFallback) or ", ""),
    ("evidenceOriginTest", " and i.commit.hi<=now", ""),
    ("evidenceOriginTest", "G::maxTime(prior.hi,i.commit.hi)+i.elapsed.hi", "prior.hi+i.elapsed.hi"),
    ("evidencePolicyTest", "lo:b[0].lo,hi:b[0].hi", "lo:b[0].hi,hi:b[0].hi"),
]


LATE_MASK_FAULTS = [
    ("lateMaskReferenceTest", "else if (residual==Set())", "else if (true)"),
    ("lateMaskReferenceTest", "Reduce(residual.union(Set(winner)))", "Reduce(residual)"),
    ("lateMaskReferenceTest", " or not(fresh.contains(winner))", ""),
    ("lateMaskActorTest", " or cut.stamp!=m.stamp", ""),
    ("lateMaskActorTest", "m.origin!=expected or ", ""),
    ("lateMaskActorTest", "adopted:f.adopted.set(id,cut.child)", "adopted:f.adopted"),
    ("lateMaskActorTest", " and alt.gpu<=solo.gpu", ""),
]


TERMINAL_FAMILY_FAULTS = [
    ("familyInformationTest", "else if (m.size()==1)", "else if (false)"),
    ("familyEnvelopeTest", "masks.forall(m=>answer", "masks.exists(m=>answer"),
    ("familyEnvelopeTest", "lo.contains(w) or hi.exclude", "hi.contains(w) or hi.exclude"),
    ("familyDemandTest", "if (s.job!=[]) joined", "if (false) joined"),
    ("familyCustodyTest", "s.live.get(c.actor)==c", "s.live.get(c.actor).actor==c.actor"),
    ("familyCustodyTest", "or c.cut!=s.cut", "or c.cut.pos!=s.cut.pos"),
    ("familyCustodyTest", "if (s.job!=[t])", "if (s.job==[] or s.job.head()._2!=t._2)"),
    ("familyCustodyTest", "value:[normalized(s.recipe.head())]", "value:[nextScratch]"),
]


RANKED_RECEIPT_FAULTS = [
    ("rankedImageTest", "and v<t", "and v>t"),
    ("rankedImageTest", "if (strength.get(t)<0) rs", "if (false) rs"),
    ("rankedTransferTest", "base+src+scratch+1>cap", "base+scratch+1>cap"),
    ("rankedTransferTest", "base+1+peak>cap", "base+peak>cap"),
    ("rankedTransferTest", "actual!=s.source", "actual.slot!=s.source.slot"),
    ("rankedTransferTest", "val code=words[actual.ordinal]", "val code=words[0]"),
    ("rankedTransferTest", 'val drained=s.with("pinned",false)', "val drained=s"),
    ("rankedTransferTest", "sameValue and currentWait and credit", "sameValue and currentWait"),
]


GUARD_CELL_FAULTS = [
    ("guardWordTest", "if (l>r) n*m else 0", "if (l<=r) n*m else 0"),
    ("guardWordTest", "if (r) -2 else p.left[word-1]", "if (false) -2 else p.left[word-1]"),
    ("guardCutTest", "left:sorted.select(t=>t!=66)", "left:sorted.select(t=>t!=66 and t!=1)"),
    ("guardCutTest", "f.cut.rule!=current.rule", "false"),
    ("guardCutTest", "f.view!=S::view(y)", "f.view.grammar!=S::view(y).grammar"),
    ("guardCutTest", "f.cut.operand!=current.operand", "false"),
    ("guardBatchTest", "val word=c.outputs[i]", "val word=c.outputs[0]"),
    ("guardBatchTest", "bound!=issueBindings(c,operands,232)",
     "bound.head().source.ticket._2!=c.slot"),
    ("guardBatchTest", "cell.binding!=subscription.source", "cell.binding.source.ticket._2!=subscription.source.source.ticket._2"),
    ("guardBatchTest", "subscription.wait!=current.key", "false"),
    ("guardBatchTest", "row.prefixState!=B::Resident", "false"),
    ("guardBatchTest", "row.held,cell.word", "true,cell.word"),
]


FIFO_HEAD_FAULTS = [
    ("fifoEvidenceTest", "e.key!=s.origin", "e.key.ticket._2!=s.origin.ticket._2"),
    ("fifoToolTest", "e.key!=s.origin", "e.key.ticket!=s.origin.ticket"),
    ("fifoEvidenceTest", "if (s.visible)", "if (true)"),
    ("fifoEvidenceTest", "| Running => e", '| Running => e.with("saved",[Failed])'),
    ("fifoEvidenceTest", '| DeviceError => e.with("saved",[Failed])', '| DeviceError => e.with("saved",[Values([193])])'),
    ("fifoToolTest", "mode==Head and i!=0", "mode==Head and i!=1"),
    ("fifoToolTest", "e.saved!=[] or mode==Callbacks", "false or mode==Callbacks"),
    ("fifoEvidenceTest", "if (c.prefill and current and ok)", "if (c.prefill and current)"),
    ("fifoScheduleTest", "mode==Both or j==0", "mode==Both or j==1"),
    ("fifoScheduleTest", "i<start", "i<=start"),
]


WEIGHT_WINDOW_FAULTS = [
    ("physicalTailTest", "users.fold(0,(acc,d)=>high(acc,d))", "users.fold(4,(acc,d)=>low(acc,d))"),
    ("physicalTailTest", "blocked or users.size()==0", "users.size()==0"),
    ("rollingCapTest", "    s.first\n", "    if (s.first<0) s.depth else s.first\n"),
    ("nativeSpanTest", "if (interiorGlobal) 0 else", "if (interiorGlobal) selected.size() else"),
    ("inventoryTest", "s.seen+s.pending < limit", "s.seen+s.pending <= limit"),
    ("coldReceiptTest", "ticket == s.epoch and not(s.borrowed)", "not(s.borrowed)"),
    ("fullPressureTest", "band(state._1)==band(state._1+state._2)", "band(state._1)<=band(state._1+state._2)"),
    ("fusionTest", "accum(a._2,p._2)", "accum(a._2,p._1)"),
    ("coalescingTest", "map(r=>r/bm)", "map(r=>0)"),
    ("nextWaveTest", "actualTiles(4)+actualTiles(4+q)", "actualTiles(4)+actualTiles(4)+actualTiles(q)"),
    ("deadlineWindowTest", "p.slot+p.firstLo+p.secondLo-p.joinedHi", "p.slot+p.firstLo+p.secondLo-p.joinedHi+1"),
    ("deadlineWindowTest", "low(p.firstDue,p.secondDue)-p.joinedHi", "p.secondDue-p.joinedHi"),
    ("ownerOrderTest", "o.partnerGen==o.currentGen", "o.partnerGen>0"),
    ("ownerOrderTest", 'o.outcome!="open" or t<p.slot', 't<p.slot'),
    ("noShowTest", "if (join or t>=cutoff(p))", "if (join)"),
]


ATTENTION_REPLAY_FAULTS = [
    ("sameRevisionForkTest", "and p.handle==r.handle", ""),
    ("incompleteJournalTest", "and p.complete", ""),
    ("staleRevisionTest", "and lease\n", "\n"),
    ("changedQueryTest", "and p.key==demand", ""),
    ("earliestEditTest", "and e.tile/4<n", ""),
    ("lateCallbackTest", "expected.root==liveRoot", "true"),
    ("ownerSchedulesTest", "not(consumed)", "true"),
    ("orderedReplayTest", "if(first==4 or interior) first else 0",
     "if(first==4 or interior) 4 else 0"),
]

TRANSITION_REUSE_FAULTS = [
    ("freshInputTest", "bias:b.scale*a.bias+b.bias", "bias:a.scale*b.bias+a.bias"),
    ("hiddenObservationTest", "not(r.demandIntermediate)", "true"),
    ("providerCutTest", "and r.exactProvider", ""),
]


def check_mutations(model_name=MODEL, pattern="^syntax.*Test$", faults=FAULTS, directory=MODELS):
    lp_dir = os.environ.get("KONTINUUM_LEAN_POO_DIR", "../lean-poo")
    lp_bin = Path(lp_dir) / ".lake" / "build" / "bin" / "leanpoo-quint"
    if lp_bin.is_file() and os.access(lp_bin, os.X_OK):
        with TemporaryDirectory() as temp:
            manifest = Path(temp) / "faults.tsv"
            manifest.write_text("\n".join(f"{c}\t{o}\t{m}" for c, o, m in faults) + "\n")
            run(
                [
                    str(lp_bin),
                    "--fault-check",
                    "--spec",
                    str(directory / model_name),
                    "--manifest",
                    str(manifest),
                    "--match",
                    pattern,
                    "--backend",
                    "typescript",
                ],
                check=True,
            )
        return
    source = (directory / model_name).read_text()
    command = ["quint", "test", "--backend=typescript", "--match"]
    run([*command, pattern, directory / model_name], check=True)
    with TemporaryDirectory() as temp:
        model = copytree(directory, Path(temp) / "models") / model_name
        for case, original, mutant in faults:
            if source.count(original) != 1:
                raise ValueError(f"Expected exactly one occurrence of {original!r}")
            model.write_text(source.replace(original, mutant))
            result = run([*command, f"^{case}$", model], stdout=PIPE, stderr=STDOUT, text=True)
            if result.returncode == 0 or case not in result.stdout or "QNT508" not in result.stdout:
                raise RuntimeError(f"Expected failed assertion in {case} for {mutant!r}\n{result.stdout}")
            print(f"{case} rejected {mutant!r}", flush=True)


MARLIN_RETRIEVAL_FAULTS = [
    ("coherentPathTest", "s.live.intersect(row)", "row"),
    ("rankedFenceTest", "precedes(saved[saved.length()-1],i)", "not(precedes(i,saved[saved.length()-1]))"),
    ("missingRankTest", "saved.length()==k", "saved.length()<=k"),
    ("journalGapTest", "m.edits.indices().subseteq(delivered)", "true"),
    ("journalGapTest", "m.child==tip and ", ""),
    ("ownerAdoptionTest", "stamp.lease==now.lease", "true"),
    ("ownerAdoptionTest", "now.allowed and ", ""),
    ("selectorIdentityTest", "tree.select(n => n.path==q)", "tree.select(n => n.atByte==12)"),
    ("selectorIdentityTest", "tree.select(n => n.path==q)", "tree.select(n => n.path.symbol==q.symbol)"),
    ("graphRelocationTest", "members.union(Set(f.id))", "members.union(Set(f.line))"),
    ("selectorIdentityTest", "pos:s.pos+p.width", "pos:s.pos"),
    ("structuralOrderTest", "sortValues[a]<sortValues[b]", "a<b"),
    ("typedRegionTest", "7*prior + pointwise", "0*prior + pointwise"),
    ("interiorFamilyTest", "inner.slot==k and i!=invalidAt", "inner.slot==k"),
    ("verificationCostTest", "else s)", "else (false,s._2 + prices[p]))"),
]


ORG_BUFFER_FAULTS = [
    ("quietBurstTest", 's.with("c",c)', '{...s,c:c,ready:[]}'),
    ("quietBurstTest", "eligible(s).size()==0 or ", ""),
    ("revokedAtUseTest", "and allowed(s.c,r) and readyFor", "and readyFor"),
    ("distinctViewTest", "domain:c.domain,mode:c.mode", "domain:0,mode:c.mode"),
    ("distinctViewTest", "and c.rev==r.rev ", " "),
    ("retiringTicketTest", 's.with("wait",s.wait.exclude(Set(r)))',
     '{...s,wait:s.wait.exclude(Set(r)),flight:[]}'),
    ("sameKeyOldTicketTest", "s.flight!=[t]", "s.flight==[] or s.flight[0].key!=t.key"),
    ("gapBoundaryTest", "s.paid+q < build", "s.paid+q <= build"),
    ("gapBoundaryTest", "returns and not(end.held)", "not(end.held)"),
]


REGION_PLACEMENT_FAULTS = [
    ("frontierOracleTest", "after.get(left).get(missMask) + (if (not(x.parent) or u.contains(x.id))",
     "after.get(left).get(missMask) + (if (not(x.parent) or keepMask.contains(x.id))"),
    ("physicalOracleTest", "val later = if (x.parent) u else u.union(x.deps)", "val later = if (x.parent) u else x.deps"),
    ("physicalOracleTest", "prev.price+x.holding", "prev.price"),
    ("physicalOracleTest", "if (not(x.ok) or x.pages>left) miss else {", "if (x.pages>left) miss else {"),
    ("parentAlternativeTest", "previous.get(left-x.pages).get(u)", "previous.get(left).get(u)"),
    ("complementTest", "val charged = if (not(x.parent) or u.contains(x.id))", "val charged = if (not(x.parent))"),
    ("graphAdmissionTest", "x.deps.subseteq(producers)", "true"),
    ("graphAdmissionTest", "ids(xs).size()==xs.length()", "true"),
    ("currentUseTest", "old==current and lease", "old.op==current.op and lease"),
    ("planningGateTest", "price*x.pages) else x.work))-price*b", "price*x.pages) else x.work))"),
]


READ_WINDOW_FAULTS = [
    ("variableLeaseTest", "pool[b].hi<pool[i].hi", "pool[b].lo<pool[i].lo"),
    ("frontierTest", "or r.lo<=s.front", "or r.lo<s.front"),
    ("warmAndDeadlineTest", "rs[i].hi<=endTick", "true"),
    ("causalCutTest", "o.issue>=seen+turn", "o.issue>=seen"),
    ("causalCutTest", "o.issue+cold<=o.value.lo", "o.issue<=o.value.lo"),
    ("causalCutTest", "readers<=o.fanout", "true"),
    ("causalCutTest", "o.pages<=free", "true"),
    ("rebindTest", "s.serial==original.gen and ", ""),
    ("rebindTest", "alarm.epoch==epoch and ", ""),
    ("rebindTest", "held.lo<=t and t<=held.hi", "true"),
    ("rebindTest", "w.lo<=t and t<=w.hi", "true"),
    ("onlineOracleTest", "activate=urgent and", "activate=pending.size()>0 and"),
    ("actorDeliveryTest", "if (booked) span(t,t+3)", "if (booked) span(t,t+2)"),
    ("proposalTest", "i==j or\n        pool.indices().forall", "i==j or\n        kept.forall"),
]


CHOICE_ELIMINATION_FAULTS = [
    ("choiceOracleTest", "incident(fs,k,false).append", "[].append"),
    ("choiceOracleTest", "accepts(use,w+2^k)", "accepts(use,w)"),
    ("choiceMultiplicityTest", "accepts(use,w) or accepts(use,w+2^k)",
     "accepts(use,w)!=accepts(use,w+2^k)"),
    ("choiceSeparatorTest", "not(local.keys.subseteq(f.keys))", "false"),
    ("choiceSeparatorTest", "order.indices().exists(i=>bound.contains(order[i]))", "false"),
    ("choiceSeparatorTest", "not(residual.subseteq(bound))", "false"),
    ("choiceSeparatorTest", "| Unknown => NeedCheck", "| Unknown => Impossible"),
    ("choiceOrderTest", "p.peak>cap or ", ""),
    ("choiceChainTest", "bound.size()>cap or ", ""),
    ("choiceChainTest", "s.visits+2^width", "s.visits+width"),
    ("choiceDeliveryTest", "r.pub.key==want", 'r.pub.key.with("law",want.law)==want'),
    ("choiceDeliveryTest", "r.pub.key==want", 'r.pub.key.with("outsideCoverage",want.outsideCoverage)==want'),
    ("choiceDeliveryTest", "r.registration==generation and", ""),
    ("choiceDeltaTest", "fresh.exclude(old).intersect(local)", "old.exclude(fresh).intersect(local)"),
    ("choiceEvictedOracleTest", "universe.exclude(no.flatten())", "universe"),
    ("choiceEvictedWitnessTest", "p.intersect(permitted).subseteq(query)", "p.subseteq(query)"),
    ("choiceEvictedWitnessTest", "p.intersect(permitted).subseteq(query)", "p.intersect(query)!=Set()"),
    ("choiceEvictedWitnessTest", "if(yes.exists(p=>p.intersect(permitted)==Set()))", "if(false)"),
    ("choiceEvictedScopeTest", "o.key!=k or o.cut!=rev or", "o.key!=k or"),
    ("choiceEvictedScopeTest", "not(supported(o)) or", ""),
]

SUMMARY_FAULTS = [
    ("summaryCorrelationTest", "limit(b.get(e),live.exclude(yes))", "b.get(e)"),
    ("summaryOracleTest", "a.escape.intersect(b.clean.union(b.escape))", "a.escape"),
    ("summaryResumeTest", "times(a.get(n.key),b.get(e))", "times(a.get(0),b.get(e))"),
    ("summaryResumeTest", "if(e==n.key) zero else a.get(e)", "a.get(e)"),
    ("summaryOpaqueTest", 'n.op=="opaque") {clean:live,escape:live}', 'n.op=="opaque") {clean:live,escape:Set()}'),
    ("summaryPackingTest", "n.rows.fold(live", "n.rows.fold(0.to(89)"),
    ("summaryGapTest", 'or n.key==0) and (n.op!="attach"', 'or true) and (n.op!="attach"'),
    ("summaryAllExitsTest", "ports.fold(live,(s,e)=>s.exclude", "Set(0).fold(live,(s,e)=>s.exclude"),
    ("summaryCustodyTest", "r.who==s.lane", "r.who.key.owner==s.lane.key.owner"),
    ("summaryCustodyTest", "r.who==s.lane", 'r.who.with("cover",s.lane.cover)==s.lane'),
    ("summaryCustodyTest", "r.who==s.lane", 'r.who.with("valuation",s.lane.valuation)==s.lane'),
    ("summaryCustodyTest", "r.at==s.at", "r.at.shape==s.at.shape"),
    ("summaryParkedHomeTest", "r.origin!=t or ", ""),
    ("summaryParkedHomeTest", "r.at.index==h.head\n", "true\n"),
    ("summaryParkedHomeTest", "r.at.index==h.head and lane.lane.live", "lane.lane.live"),
    ("summarySharedFlightTest", "e.who==lane.lane", "e.who.profile==lane.lane.profile"),
    ("summarySharedFlightTest", "lane.lane.key.owner==w.id and", ""),
    ("summaryEightStagesTest", "columns.get(2*k).union(columns.get(2*k+1))",
     "columns.get(2*k).intersect(columns.get(2*k+1))"),
]

REGIONAL_COMMIT_FAULTS = [
    ("regionalPremiumTest", "if(g>floor) g-floor else 0", "0"),
    ("regionalGlobalOracleTest", "pure val bridges=boundary(0.to(9),region,Set(8))", "pure val bridges=Set()"),
    ("regionalScopeTest", "if(abort) Set(Set()) else Set()", "Set()"),
    ("regionalScopeTest", "bill(p,g)<g", "bill(p,g)<=g"),
    ("regionalPairProofTest", "support.subseteq(rows) and ", ""),
    ("regionalPairProofTest", "2*effects(j).intersect(support).size()<=price(j,g)",
     "effects(j).intersect(support)==Set() or 2<=price(j,g)"),
    ("regionalTwinTest", " and currentFloor(s,q)", ""),
    ("regionalConcurrentCarryTest", "served(extra).intersect(region).subseteq(given)", "extra==Set()"),
    ("regionalFundsAndSlotTest", " or s.funds<units", ""),
    ("regionalFundsAndSlotTest", " or s.pending.size()>=s.capacity", ""),
    ("regionalFenceTest", "q.at==s.scope", "q.at.head==s.scope.head"),
    ("regionalFenceTest", "not(s.canAbort) and", "true and"),
    ("regionalFenceTest", "s.pending.contains(t)", "s.pending.exists(x=>x.plan==t.plan)"),
    ("regionalPublishRaceTest", "a.expected==s.root and ", ""),
]

PROFILE_DEMAND_FAULTS = [
    ("quietEpochTest", " or s.seen!=s.head", ""),
    ("quietEpochTest", "not(eligible(i,p)) or ", ""),
    ("peerSurvivesCancelTest", "s.waits.get(w.id)==w", "true"),
    ("receiptAfterEditTest", "s.pending.contains(t)", "s.pending.exists(r=>r.epoch==t.epoch)"),
    ("checkedCarryTest", " and s.seen==s.head and", " and"),
    ("changeBeforeUseTest", "s.epoch==w.job.epoch and s.seen==s.head", "s.seen==w.job.epoch"),
    ("grantAndNegativeReceiptTest", "s.grants.get(w.id)==w.grant and ", ""),
    ("grantAndNegativeReceiptTest", "s.terminal.contains({job:w.job,ok:true})\n  //", "finished(s,w.job)\n  //"),
    ("parkRaceTest", 'e=="check" and finished', 'e=="never" and finished'),
    ("adviceAndFirmControlTest", "if(high) i>v else i<v", "i<v"),
]

PROFILE_WITNESS_FAULTS = [
    ("witnessOracleTest", "not(crosses(e,c)) or c.watch.contains(e.key)", "true"),
    ("witnessPackingTest", "eligible.forall(k => packed.filter", "chosen.forall(k => packed.filter"),
    ("witnessPackingTest", "paths.contains(q.path) and ", ""),
    ("witnessHandoffTest", " or e!=s.journal[s.seen]", ""),
    ("witnessHandoffTest", "s.seen==s.head and s.gen.get(i)==g", "s.gen.get(i)==g"),
    ("witnessHandoffTest", "s.head!=p.at or ", ""),
    ("witnessRepairTest", "s.seen!=s.head or ", ""),
    ("witnessRepairTest", " or s.gen.get(p.id)!=p.expected", ""),
    ("witnessRepairTest", "owners(index,k).union(Set(id))", "owners(index,k)"),
    ("witnessRepairTest", "owners(index,k).exclude(Set(id))", "owners(index,k)"),
    ("witnessScopeTest", "if (e.newScope) ids else ", ""),
    ("witnessInsertionTest", ".union(byTopology)", ""),
    ("witnessBoundaryIndexTest", ".exclude(owners(s.sidePosts,e.dst))", ""),
    ("witnessBoundaryIndexTest", "rebind(s.sidePosts,p.id,old.side,p.c.side)", "s.sidePosts"),
    ("witnessBillTest", "shared+2+build+1+64+66", "shared+2+build+1+64"),
]

PROFILE_SEARCH_FAULTS = [
    ("searchOracleTest", "price(p)+children.fold", "children.fold"),
    ("searchBudgetTest", "children.exists(s => prev.get(s)<0)", "false"),
    ("searchTieTest", "xs.intersect(wins.get(w))", "xs.union(wins.get(w))"),
    ("searchTieTest", "if (ws==Set()) Set() else ws.fold", "if (ws==Set()) moves else ws.fold"),
    ("searchEvidenceTest", "r.stamp!=s.stamp or ", ""),
    ("searchEvidenceTest", "not(r.passive) or ", ""),
    ("searchEvidenceTest", 's.with("bad",true)', "s"),
    ("searchEvidenceTest", "not(s.observed.keys().subseteq(allowed))", "false"),
    ("searchEvidenceTest", "s.stamp!=live or ", ""),
    ("searchEconomicsTest", "r+c+lookups", "r+c"),
]

PROFILE_FEEDBACK_FAULTS = [
    ("feedbackOracleTest", "row[room-x.misses]", "row[room]"),
    ("feedbackStoppingTest", "high<=cap", "true"),
    ("feedbackCouplingTest", "if (g<=fee)", "if (g<fee)"),
    ("feedbackReceiptTest", 'r.endpoint!="client-terminal"', "false"),
    ("feedbackReceiptTest", "r.scope!=p.scope or ", ""),
    ("feedbackReceiptTest", "not(r.issued)", "false"),
    ("feedbackStoppingTest", "book.conflict or previous.exists(x => x!=r)", "book.conflict"),
    ("feedbackDeadlineTest", "now+queue+prefill+finish", "now+prefill+finish"),
    ("feedbackRollbackTest", "t.p.trialPub==s.root.pub and ", ""),
    ("feedbackRollbackTest", "and t.cut==s.root.cut", ""),
    ("feedbackRollbackTest", "s.active==[t] and ", ""),
    ("feedbackRollbackTest", 'if (now>=t.p.scope.cutoff) s.with("stopping",true) else', 'if (false) s.with("stopping",true) else'),
    ("feedbackRollbackTest", " or not(providerOk)", ""),
]

PROFILE_PRICING_FAULTS = [
    ("weightedOracleTest", "rows[q.lo].value+q.fee", "q.fee"),
    ("weightedOracleTest", "s.v+q.fee", "q.fee"),
    ("containmentTest", "inside(xs[i],r)", "inside(r,xs[i])"),
    ("priceFrontierTest", "p.rent*q.pages*(q.s.hi-q.s.lo+1)", "p.rent*q.pages"),
    ("certificateTest", "and d[0]==0", ""),
    ("certificateTest", "and es.indices().forall(i => {val q=es[i]", "and es.indices().filter(k => ids.contains(es[k].id)).forall(i => {val q=es[i]"),
    ("overlapDualTest", "d[i]<=d[i+1]", "true"),
    ("profileConeTest", "rent:a*x.rent+b*y.rent", "rent:a*x.rent"),
    ("warmTest", "if (q.prepaid) 0 else", "if (false) 0 else"),
    ("peakConflictTest", "t<=pool[i].s.hi) pool[i].pages", "t<pool[i].s.hi) pool[i].pages"),
    ("bindingTest", 'd.owner=="InferenceProfiles" and ', ""),
    ("bindingTest", 'd.form=="literal" and ', ""),
    ("bindingTest", "i==j or ds[j].slot!=d.slot", "true"),
    ("publicationRaceTest", "s.pub!=expected or ", ""),
    ("publicationRaceTest", "e!=stamp(s)", "e.key!=stamp(s).key"),
    ("physicalCustodyTest", "if (s.cell.flight!=[t]) s", "if (s.cell.flight==[]) s"),
    ("commonObjectiveTest", "proposed+switchFee<old", "proposed<old"),
    ("interfacePathTest", "z.cut==s.cut and ", ""),
    ("interfacePathTest", "not(fits(pool,ids,s.optionalPages,4)) or ", ""),
    ("interfacePathTest", " and z.move==s.p.move", ""),
    ("interfacePathTest", "s.p.rent<=z.upper", "s.p.rent>=0"),
]


if __name__ == "__main__":
    args = ArgumentParser(description=__doc__)
    suite = args.add_mutually_exclusive_group()
    suite.add_argument("--selected-decode", action="store_true")
    suite.add_argument("--continuation-summary", action="store_true")
    suite.add_argument("--choice-elimination", action="store_true")
    suite.add_argument("--regional-commit", action="store_true")
    suite.add_argument("--profile-demand-repair", action="store_true")
    suite.add_argument("--profile-witness-maintenance", action="store_true")
    suite.add_argument("--profile-evidence-search", action="store_true")
    suite.add_argument("--profile-service-feedback", action="store_true")
    suite.add_argument("--org-profile-pricing", action="store_true")
    suite.add_argument("--org-windows", action="store_true")
    suite.add_argument("--org-placement", action="store_true")
    suite.add_argument("--org-buffer", action="store_true")
    suite.add_argument("--marlin-retrieval", action="store_true")
    suite.add_argument("--graph-kv-reuse", action="store_true")
    suite.add_argument("--weight-window", action="store_true")
    suite.add_argument("--peer-prefix", action="store_true")
    suite.add_argument("--actor-calendar", action="store_true")
    suite.add_argument("--ranked-prompt", action="store_true")
    suite.add_argument("--lineage-packing", action="store_true")
    suite.add_argument("--lineage-cut", action="store_true")
    suite.add_argument("--cohort-window", action="store_true")
    suite.add_argument("--cohort-planning", action="store_true")
    suite.add_argument("--queue-evidence", action="store_true")
    suite.add_argument("--late-mask", action="store_true")
    suite.add_argument("--terminal-family", action="store_true")
    suite.add_argument("--ranked-receipt", action="store_true")
    suite.add_argument("--guarded-cells", action="store_true")
    suite.add_argument("--fifo-head", action="store_true")
    options = args.parse_args()
    if options.choice_elimination:
        check_mutations("continuation_choice_elimination.qnt", "^choice.*Test$", CHOICE_ELIMINATION_FAULTS,
                        MODELS.parent / "transactional-plan-rollback")
    elif options.continuation_summary:
        check_mutations("transactional-plan-rollback/continuation_demand_summary.qnt",
                        "^summary.*Test$", SUMMARY_FAULTS, MODELS.parent)
    elif options.regional_commit:
        check_mutations("profile_regional_commit.qnt", "^regional.*Test$", REGIONAL_COMMIT_FAULTS,
                        MODELS.parent / "transactional-plan-rollback")
    elif options.profile_demand_repair:
        check_mutations("transactional-plan-rollback/profile_demand_repair.qnt", ".*Test$",
                        PROFILE_DEMAND_FAULTS, MODELS.parent)
    elif options.profile_witness_maintenance:
        check_mutations("profile_witness_maintenance.qnt", "^witness.*Test$", PROFILE_WITNESS_FAULTS,
                        MODELS.parent / "transactional-plan-rollback")
    elif options.profile_evidence_search:
        check_mutations("profile_evidence_search.qnt", "^search.*Test$", PROFILE_SEARCH_FAULTS,
                        MODELS.parent / "transactional-plan-rollback")
    elif options.profile_service_feedback:
        check_mutations("profile_service_feedback.qnt", "^feedback.*Test$", PROFILE_FEEDBACK_FAULTS,
                        MODELS.parent / "transactional-plan-rollback")
    elif options.org_profile_pricing:
        check_mutations("org_context_profile_pricing.qnt", "^(weightedOracle|containment|priceFrontier|certificate|"
                        "overlapDual|profileCone|warm|peakConflict|binding|publicationRace|physicalCustody|commonObjective|interfacePath)Test$",
                        PROFILE_PRICING_FAULTS, MODELS.parent / "transactional-plan-rollback")
    elif options.org_windows:
        check_mutations("org_context_read_windows.qnt", "^(offerOracle|frontier|variableLease|causalCut|"
                        "coupledCalendar|rebind|revokeRace|onlineOracle|warmAndDeadline|actorDelivery|holdingPrice|proposal)Test$", READ_WINDOW_FAULTS,
                        MODELS.parent / "transactional-plan-rollback")
    elif options.org_placement:
        check_mutations("org_context_region_placement.qnt", ".*Test$", REGION_PLACEMENT_FAULTS,
                        MODELS.parent / "transactional-plan-rollback")
    elif options.org_buffer:
        check_mutations("org_context_demand_buffer.qnt", ".*Test$", ORG_BUFFER_FAULTS,
                        MODELS.parent / "transactional-plan-rollback")
    elif options.marlin_retrieval:
        check_mutations("marlin_retrieval_reuse.qnt", ".*Test$", MARLIN_RETRIEVAL_FAULTS,
                        MODELS.parent / "transactional-plan-rollback")
    elif options.graph_kv_reuse:
        directory = MODELS.parent / "transactional-plan-rollback"
        check_mutations("graph_kv_attention_replay.qnt", ".*Test$", ATTENTION_REPLAY_FAULTS, directory)
        check_mutations("graph_kv_transition_reuse.qnt", ".*Test$", TRANSITION_REUSE_FAULTS, directory)
    elif options.fifo_head:
        check_mutations("fifo_head_observation.qnt", "^fifo.*Test$", FIFO_HEAD_FAULTS)
    elif options.guarded_cells:
        check_mutations("guarded_head_cells.qnt", "^guard.*Test$", GUARD_CELL_FAULTS)
    elif options.ranked_receipt:
        check_mutations("ranked_receipt.qnt", "^ranked.*Test$", RANKED_RECEIPT_FAULTS)
    elif options.terminal_family:
        check_mutations("terminal_family.qnt", "^family.*Test$", TERMINAL_FAMILY_FAULTS)
    elif options.late_mask:
        check_mutations("late_mask_head.qnt", "^lateMask.*Test$", LATE_MASK_FAULTS)
    elif options.queue_evidence:
        check_mutations("queue_evidence.qnt", "^evidence.*Test$", QUEUE_EVIDENCE_FAULTS)
    elif options.cohort_planning:
        check_mutations("cohort_planning.qnt", "^planner.*Test$", PLANNER_FAULTS)
    elif options.cohort_window:
        check_mutations("cohort_window.qnt", "^window.*Test$", WINDOW_FAULTS)
    elif options.lineage_cut:
        check_mutations("lineage_prefix_cut.qnt", "^cut.*Test$", CUT_FAULTS)
    elif options.lineage_packing:
        check_mutations("lineage_attention.qnt", "^lineageCohortPriceTest$", PACKING_FAULTS)
    elif options.ranked_prompt:
        check_mutations("ranked_prompt.qnt", "^rank.*Test$", RANK_FAULTS)
    elif options.actor_calendar:
        check_mutations("actor_permit_calendar.qnt", "^calendar.*Test$", CALENDAR_FAULTS)
    elif options.peer_prefix:
        check_mutations("peer_prefix_retirement.qnt", "^prefix.*Test$", PEER_FAULTS)
    elif options.weight_window:
        check_mutations("weight_window_decisions.qnt", ".*Test$", WEIGHT_WINDOW_FAULTS)
    elif options.selected_decode:
        check_mutations("selected_decode.qnt", "^selected.*Test$", SELECTED_FAULTS)
    else:
        check_mutations()
