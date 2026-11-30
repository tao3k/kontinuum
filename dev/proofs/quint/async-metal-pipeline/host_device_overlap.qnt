// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
module host_device_overlap {
  // A's previous GPU result has retired into owner-held storage. A worker
  // builds its successor mask. B already has a ready input and another slot.
  type S = { independent: bool, rev: int, job: int, computed: bool, mask: int,
             publications: int, aIssued: bool, bStage: int }
  pure def start(independent: bool): S = { independent: independent, rev: 0, job: 0,
    computed: false, mask: -1, publications: 0, aIssued: false, bStage: 0 }
  pure def changeFacts(s: S): S =
    if (s.rev == 0 and s.publications == 0) { ...s, rev: 1 } else s
  pure def restage(s: S): S =
    if (s.job != s.rev) { ...s, job: s.rev, computed: false } else s
  pure def work(s: S): S = { ...s, computed: true }
  pure def publish(s: S): S =
    if (s.computed and s.job == s.rev and s.publications == 0)
      { ...s, mask: s.job, publications: 1 } else s
  pure def issueA(s: S): S =
    if (s.mask == s.rev and s.publications == 1 and (s.independent or s.bStage != 1))
      { ...s, aIssued: true } else s
  pure def issueB(s: S): S =
    if (s.bStage == 0 and (s.independent or (s.publications == 1 and not(s.aIssued))))
      { ...s, bStage: 1 } else s
  pure def retireB(s: S): S = if (s.bStage == 1) { ...s, bStage: 2 } else s
  pure def edges(s: S): Set[S] = Set(changeFacts(s),restage(s),work(s),publish(s),issueA(s),issueB(s),retireB(s))
  pure def safe(s: S): bool = and {
    s.publications == 0 or s.publications == 1,
    s.mask == (if (s.publications == 1) s.rev else -1),
    not(s.aIssued) or s.mask == s.rev,
    s.independent or s.bStage != 1 or (s.publications == 1 and not(s.aIssued)),
  }
  pure val states = 1.to(10).fold(Set(start(true),start(false)),
    (ss,_) => ss.fold(ss,(acc,s) => acc.union(edges(s))))
  run overlapClosureTest = assert(states.forall(s => safe(s) and edges(s).subseteq(states)))
  run independentPipelineTest = {
    val s = start(true)
    val inflight = issueB(s)
    val joined = publish(work(inflight))
    assert(and {
      inflight.bStage == 1, not(inflight.aIssued), issueA(work(inflight)) == work(inflight),
      work(inflight) == issueB(work(s)), joined == issueB(publish(work(s))),
      issueA(joined).aIssued, issueA(joined).bStage == 1, publish(joined) == joined,
      issueB(start(false)) == start(false),
    })
  }
  run staleMaskAndConflictTest = {
    val stale = work(changeFacts(start(true)))
    val repaired = publish(work(restage(stale)))
    val shared = issueB(publish(work(start(false))))
    assert(and {
      stale.job != stale.rev, publish(stale) == stale, not(issueA(stale).aIssued),
      repaired.mask == 1, issueA(repaired).aIssued,
      issueA(shared) == shared, issueA(retireB(shared)).aIssued,
      not(safe({ ...stale, mask: 0, publications: 1 })),
      not(safe({ ...start(true), aIssued: true })),
      not(safe({ ...shared, aIssued: true })),
    })
  }
}
