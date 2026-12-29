;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-based verification for the converged pure-runtime Yuanxu Features:
;;;   1. `(emmu-kv +epistemic-mmu)` full workflow (`cst`, `expert-vm`, `coordinator`, `agent-protocol`)
;;;   2. `(emmu-kv +subspace-head-bank)` (`bank`, `scorer`, `governor`)
;;;   3. `(decode +spec-verify-lanes)`
;;;   4. `(emmu-kv +branch-lease-lane)`
;;;   5. `(emmu-kv +slab-buffer-pool)`
;;;   6. `(emmu-kv +epoch-ledger)`
;;;   7. `(concurrency +adaptive-actor-plan)`

(import :std/test
        (only-in :clan/poo/object .o .@)
        :tao3k/kontinuum/runtime/emmu-kv/features/epistemic-mmu/types
        :tao3k/kontinuum/runtime/emmu-kv/features/epistemic-mmu/arena
        :tao3k/kontinuum/runtime/emmu-kv/features/epistemic-mmu/frame
        :tao3k/kontinuum/runtime/emmu-kv/features/epistemic-mmu/cst
        :tao3k/kontinuum/runtime/emmu-kv/features/epistemic-mmu/expert-vm
        :tao3k/kontinuum/runtime/emmu-kv/features/epistemic-mmu/agent-protocol
        :tao3k/kontinuum/runtime/emmu-kv/features/epistemic-mmu/objects
        (prefix-in :tao3k/kontinuum/runtime/emmu-kv/features/epistemic-mmu/interface emmu.)
        :tao3k/kontinuum/runtime/residency/features/subspace-head-bank/types
        :tao3k/kontinuum/runtime/residency/features/subspace-head-bank/bank
        :tao3k/kontinuum/runtime/residency/features/subspace-head-bank/governor
        :tao3k/kontinuum/runtime/residency/features/subspace-head-bank/objects
        (prefix-in :tao3k/kontinuum/runtime/residency/features/subspace-head-bank/interface shb.)
        :tao3k/kontinuum/runtime/epistemic-collapse/features/spec-verify-lanes/types
        :tao3k/kontinuum/runtime/epistemic-collapse/features/spec-verify-lanes/lanes
        :tao3k/kontinuum/runtime/epistemic-collapse/features/spec-verify-lanes/objects
        (prefix-in :tao3k/kontinuum/runtime/epistemic-collapse/features/spec-verify-lanes/interface svl.)
        :tao3k/kontinuum/runtime/emmu-kv/features/branch-lease-lane/types
        :tao3k/kontinuum/runtime/emmu-kv/features/branch-lease-lane/lane
        :tao3k/kontinuum/runtime/emmu-kv/features/branch-lease-lane/objects
        (prefix-in :tao3k/kontinuum/runtime/emmu-kv/features/branch-lease-lane/interface bll.)
        :tao3k/kontinuum/runtime/emmu-kv/features/slab-buffer-pool/types
        :tao3k/kontinuum/runtime/emmu-kv/features/slab-buffer-pool/pool
        :tao3k/kontinuum/runtime/emmu-kv/features/slab-buffer-pool/objects
        (prefix-in :tao3k/kontinuum/runtime/emmu-kv/features/slab-buffer-pool/interface sbp.)
        :tao3k/kontinuum/runtime/emmu-kv/features/epoch-ledger/types
        :tao3k/kontinuum/runtime/emmu-kv/features/epoch-ledger/ledger
        :tao3k/kontinuum/runtime/emmu-kv/features/epoch-ledger/objects
        (prefix-in :tao3k/kontinuum/runtime/emmu-kv/features/epoch-ledger/interface epl.)
        :tao3k/kontinuum/runtime/concurrency/features/adaptive-actor-plan/types
        :tao3k/kontinuum/runtime/concurrency/features/adaptive-actor-plan/plan
        :tao3k/kontinuum/runtime/concurrency/features/adaptive-actor-plan/objects
        (prefix-in :tao3k/kontinuum/runtime/concurrency/features/adaptive-actor-plan/interface aap.))

(export emmu-kv-subspace-lease-pool-ledger-and-actor-plan-features-pbt-test)

(def emmu-kv-subspace-lease-pool-ledger-and-actor-plan-features-pbt-test
  (test-suite "Converged epistemic-mmu workflow, subspace-head-bank, spec-verify-lanes, branch-lease-lane, slab-buffer-pool, epoch-ledger and adaptive-actor-plan Yuanxu Features"

    (test-case "zero server forwarding shims remain for all twelve deleted server modules"
      (for-each
        (lambda (p) (check (file-exists? p) => #f))
        '("server/actor-protocol/epistemic-mmu-cst.ss"
          "server/actor-protocol/epistemic-mmu-expert-vm.ss"
          "server/actor-protocol/epistemic-mmu-coordinator.ss"
          "server/actor-protocol/epistemic-mmu-agent-protocol.ss"
          "server/http-plane/features/microkernel-gateway/subspace-head-bank.ss"
          "server/http-plane/features/microkernel-gateway/subspace-head-scorer.ss"
          "server/http-plane/features/microkernel-gateway/subspace-head-bank-governor.ss"
          "server/scheduler-plane/features/speculative-cascade/spec-verify-lanes.ss"
          "server/actor-protocol/branch-lease-lane.ss"
          "server/actor-protocol/slab-buffer-pool.ss"
          "server/actor-protocol/epoch-ledger.ss"
          "server/actor-protocol/adaptive-actor-plan.ss")))

    (test-case "(emmu-kv +epistemic-mmu) workflow interface: Split-Merkle CST diff, residency plan & agent protocol sexp roundtrip"
      (let* ((refined ((.@ emmu.Feature refine) (.o)))
             (slot    (.@ refined epistemic-mmu))
             (wf      (.@ slot epistemic-mmu-workflow-iface)))
        (check (EpistemicMmuWorkflowIface? wf) => #t)
        (let* ((t0   (EpistemicMmuWorkflowIface-cst-from-plain-text wf 7 '("alpha" "beta" "gamma") 32))
               (t1   (emmu-cst-edit-child 7 t0 '(1) "beta-edited" 32))
               (plan (EpistemicMmuWorkflowIface-cst-diff-and-plan wf t0 t1)))
          (check (emmu-diff-plan? plan) => #t)
          (check (emmu-diff-plan-total-tokens plan) => 96)
          (check (emmu-diff-plan-emmu-recompute-tokens plan) => 32)
          (check (fx< (emmu-diff-plan-emmu-recompute-tokens plan)
                      (emmu-diff-plan-prefix1d-recompute-tokens plan)) => #t))
        (let* ((prof (.o profile-id: 'unit-moe n-layers: 8 hidden-dim: 1024
                         n-routed-experts: 16 n-experts-per-tok: 2 moe-ffn-dim: 256
                         vocab-size: 32000 weight-dtype: 'q4_0))
               (rp   (EpistemicMmuWorkflowIface-plan-host-residency wf prof (* 32 1024 1024 1024) #f)))
          (check (emmu-residency-plan? rp) => #t)
          (check (emmu-residency-plan-fits-in-host-ram? rp) => #t))
        (check (EpistemicMmuWorkflowIface-agent-id-valid? wf "req-clean-id") => #t)
        (check (EpistemicMmuWorkflowIface-agent-id-valid? wf "") => #f)
        (let* ((h32 (make-u8vector 32 5))
               (fr  (make-emmu-interop-frame h32 h32 +emmu-role-spine+ '((0 . 8)) 120 11))
               (bud (make-emmu-escape-budget 4 #t #t 800.0))
               (req (make-emmu-agent-request +emmu-agent-protocol-version+ "req-1" 'unit-moe 'sse 'exact-0ulp fr bud))
               (sx  (EpistemicMmuWorkflowIface-agent-request->sexp wf req))
               (rt  (EpistemicMmuWorkflowIface-sexp->agent-request wf sx)))
          (check (EpistemicMmuWorkflowIface-agent-request-valid? wf req) => #t)
          (check (emmu-agent-request? rt) => #t)
          (check (emmu-agent-request-request-id rt) => "req-1"))))

    (test-case "(emmu-kv +subspace-head-bank) interface: bounded lease conservation & live UMA budget governor"
      (let* ((refined ((.@ shb.Feature refine) (.o)))
             (slot    (.@ refined subspace-head-bank))
             (iface   (.@ slot subspace-head-bank-iface)))
        (check (SubspaceHeadBankIface? iface) => #t)
        (let* ((next-h (box 10))
               (bk     (new-i8mm-head-bank
                         max-slots: 3
                         idle-ttl-ms: 60000
                         open-fn: (lambda (_v _hd _mr _mc)
                                    (let ((h (+ (unbox next-h) 1)))
                                      (set-box! next-h h)
                                      h))
                         close-fn: void
                         clock-fn: (lambda () 1000)))
               (gov    (SubspaceHeadBankIface-create-governor
                         iface bk (* 64 1024 1024) (* 32 1024 1024) 5000 (* 8 1024 1024)
                         (lambda () '((ok? . #t) (live-avail-mib . 512) (total-ram-mib . 4096) (os-pressure-level . 0))))))
          (let-values (((ok? code lease) (SubspaceHeadBankIface-acquire! iface bk 42 1024 256 1 8)))
            (check ok? => #t)
            (check code => 200)
            (check (SubspaceHeadBankIface-release! iface bk lease) => #t)
            (check (SubspaceHeadBankIface-release! iface bk lease) => #f))
          (let-values (((eff uok? _umib) (SubspaceHeadBankIface-governor-effective-budget iface gov)))
            (check uok? => #t)
            (check (> eff 0) => #t))
          (let ((gtel (SubspaceHeadBankIface-governor-telemetry iface gov)))
            (check (hash-get gtel "byte_conservation_ok") => #t))
          (let-values (((closed-n rem) (SubspaceHeadBankIface-drain! iface bk)))
            (check closed-n => 1)
            (check rem => 0))
          (let ((tel (SubspaceHeadBankIface-telemetry iface bk)))
            (check (hash-get tel "leaked_handles") => 0)
            (check (hash-get tel "conservation_ok") => #t)))))

    (test-case "(decode +spec-verify-lanes) interface: 4-state mask outcome, scratch lanes & newest-first history"
      (let* ((refined ((.@ svl.Feature refine) (.o)))
             (slot    (.@ refined spec-verify-lanes))
             (iface   (.@ slot spec-verify-lanes-iface)))
        (check (SpecVerifyLanesIface? iface) => #t)
        (check (SpecVerifyLanesIface-resolve-mask-outcome iface #f #f #f #f 0) => 'unconstrained)
        (check (SpecVerifyLanesIface-resolve-mask-outcome iface #t #f #f #f 0) => 'mask-failed)
        (check (SpecVerifyLanesIface-resolve-mask-outcome iface #t #t #f #f 0) => 'unsat)
        (check (SpecVerifyLanesIface-resolve-mask-outcome iface #t #t #f #f 5) => 'ready)
        (SpecVerifyLanesIface-reset-metrics! iface)
        (check (SpecVerifyLanesIface-waves-count iface) => 0)
        (let ((lanes (SpecVerifyLanesIface-ensure-lanes! iface 2)))
          (check (vector? lanes) => #t)
          (check (fx>= (vector-length lanes) 2) => #t))
        (let ((sh   (make-s32vector 8 0))
              (toks (s32vector 10 20 30 40)))
          (let ((n (SpecVerifyLanesIface-fill-newest-first-hist! iface sh toks 0 2 '(9 8))))
            (check n => 4)
            (check (s32vector-ref sh 0) => 20)
            (check (s32vector-ref sh 1) => 10)
            (check (s32vector-ref sh 2) => 9)
            (check (s32vector-ref sh 3) => 8)))))

    (test-case "(emmu-kv +branch-lease-lane) interface: suffix planning & wait-free drain-before-destroy table"
      (let* ((refined ((.@ bll.Feature refine) (.o)))
             (slot    (.@ refined branch-lease-lane))
             (iface   (.@ slot branch-lease-lane-iface)))
        (check (BranchLeaseLaneIface? iface) => #t)
        (check (boolean? (BranchLeaseLaneIface-should-probe? iface 256)) => #t)
        (let-values (((start len) (BranchLeaseLaneIface-plan-suffix iface 16 6)))
          (check start => 6)
          (check len => 10))
        (let ((tbl (BranchLeaseLaneIface-open-table! iface 8)))
          (unwind-protect
            (begin
              (check (BranchLeaseLaneIface-table-closed? iface tbl) => #f)
              (check (BranchLeaseLaneIface-table-active-ops iface tbl) => 0)
              (let-values (((rc _w) (BranchLeaseLaneIface-park! iface tbl 0 101 1 50 4 8 (make-u8vector 32 3))))
                (check rc => +bs-st-ok+))
              (check (integer? (BranchLeaseLaneIface-mark-dirty! iface tbl 0)) => #t)
              (check (list? (BranchLeaseLaneIface-stats iface tbl)) => #t))
            (BranchLeaseLaneIface-close-table! iface tbl))
          (check (BranchLeaseLaneIface-table-closed? iface tbl) => #t))))

    (test-case "(emmu-kv +slab-buffer-pool) interface: bounded reuse, hits & one-shot lease release"
      (let* ((refined ((.@ sbp.Feature refine) (.o)))
             (slot    (.@ refined slab-buffer-pool))
             (iface   (.@ slot slab-buffer-pool-iface)))
        (check (SlabBufferPoolIface? iface) => #t)
        (let ((pool (SlabBufferPoolIface-create-pool iface 1024 2 1)))
          (let-values (((buf1 from1?) (SlabBufferPoolIface-acquire! iface pool 512 #f)))
            (check from1? => #t)
            (check (u8vector-length buf1) => 1024)
            (let ((ls (SlabBufferPoolIface-create-lease iface pool buf1 512)))
              (check (SlabBufferPoolIface-release-lease! iface ls) => #t)
              (check (SlabBufferPoolIface-release-lease! iface ls) => #f)))
          (let ((st (SlabBufferPoolIface-stats iface pool)))
            (check (cdr (assq 'hits st)) => 1)
            (check (cdr (assq 'releases st)) => 1)
            (check (cdr (assq 'inflight st)) => 0)))))

    (test-case "(emmu-kv +epoch-ledger) interface: monotonic boot advance & commit persistence"
      (let* ((refined ((.@ epl.Feature refine) (.o)))
             (slot    (.@ refined epoch-ledger))
             (iface   (.@ slot epoch-ledger-iface))
             (path    (string-append "/tmp/kont-epoch-ledger-pbt-"
                                     (number->string (inexact->exact (floor (* 1000000.0 (time->seconds (current-time))))))
                                     ".bin")))
        (check (EpochLedgerIface? iface) => #t)
        (unwind-protect
          (let* ((l1 (EpochLedgerIface-open-and-advance! iface path))
                 (e1 (EpochLedgerIface-current iface l1)))
            (check e1 => 1)
            (check (EpochLedgerIface-commit! iface l1 3) => 3)
            (check (EpochLedgerIface-current iface l1) => 3)
            (let* ((l2 (EpochLedgerIface-open-and-advance! iface path))
                   (e2 (EpochLedgerIface-current iface l2)))
              (check e2 => 4)))
          (when (file-exists? path)
            (delete-file path)))))

    (test-case "(concurrency +adaptive-actor-plan) interface: hardware-adaptive sizing & monotonic pressure scaling"
      (let* ((refined ((.@ aap.Feature refine) (.o)))
             (slot    (.@ refined adaptive-actor-plan))
             (iface   (.@ slot adaptive-actor-plan-iface)))
        (check (AdaptiveActorPlanIface? iface) => #t)
        (let* ((hw   (AdaptiveActorPlanIface-probe-hardware iface))
               (p-lo (AdaptiveActorPlanIface-compute-plan iface 8 4 16384 16384 0))
               (p-hi (AdaptiveActorPlanIface-compute-plan iface 8 4 16384 16384 2))
               (al   (AdaptiveActorPlanIface-plan->alist iface p-lo)))
          (check (adaptive-hardware-sample? hw) => #t)
          (check (fx>= (adaptive-actor-plan-shard-count p-lo)
                       (adaptive-actor-plan-shard-count p-hi)) => #t)
          (check (fx>= (adaptive-actor-plan-mailbox-capacity p-lo)
                       (adaptive-actor-plan-mailbox-capacity p-hi)) => #t)
          (check (cdr (assq 'shard-count al)) => (adaptive-actor-plan-shard-count p-lo)))
        (AdaptiveActorPlanIface-reset-telemetry! iface)
        (check (list? (AdaptiveActorPlanIface-telemetry-snapshot iface)) => #t)))))
