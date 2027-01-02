;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Atomic Lean-Scheme C-ABI Equivalence PBT: Cold Expert Trim, Daemon Tier-1,
;;; Delimited Gateway, DAG Digest & Worker Cadence (11 laws).
;;; (`t/yanxu/Runtime/lean-equivalence/trim-gateway-and-dag-oracle-test.ss`)

(import :std/test
        :tao3k/kontinuum/runtime/substrate-actuators/blind-proof-kernel-adapter
        :tao3k/kontinuum/std/testing/lean-equivalence-oracle
        (prefix-in :tao3k/kontinuum/runtime/wavefront/features/quaternary-state-manifold/interface qsm.)
        (only-in :tao3k/kontinuum/std/contracts/platform-catalog-port-capability dag-desc-compute-digest-fields)
        (only-in :tao3k/kontinuum/compiler/graph-ir/dag-lowerer
                 scheme-dag-digest-fnv64 +dag-known-flags-mask+ +dag-require-0ulp+ +dag-fast-only-flags-mask+))

(export trim-gateway-and-dag-oracle-test
        step-trim-gateway-and-dag-oracle!)

(declare (block) (standard-bindings) (extended-bindings))

(def (step-trim-gateway-and-dag-oracle! rng chk!)
  (let ((moe? (oracle-bool! rng)) (act? (oracle-bool! rng)) (hd (oracle-next! rng 8)) (hc (oracle-next! rng 5))
        (rss (fx* 128 (oracle-next! rng 80))) (cap (fx* 256 (oracle-next! rng 32))) (pr (oracle-next! rng 3)))
    (chk! "kont_eq_cold_expert_trim_action" (qsm.cold-expert-trim-action moe? act? hd hc rss cap pr) moe? act? hd hc rss cap pr))
  (let ((sd? (oracle-bool! rng)) (en? (oracle-bool! rng)) (pr (oracle-next! rng 3)) (ar (oracle-next! rng 6)) (ma (oracle-next! rng 4)) (ig (oracle-next! rng 4)))
    (chk! "kont_eq_daemon_tier1_verify_admission" (qsm.daemon-tier1-verify-admission sd? en? pr ar ma ig) sd? en? pr ar ma ig))
  (let ((ci (oracle-next! rng 20)) (tl (if (fx= (oracle-next! rng 6) 0) 300 (oracle-next! rng 24))) (ts (oracle-next! rng 24)) (mt (oracle-next! rng 24)))
    (chk! "kont_eq_bucket3_cadence_telemetry_healthy" (qsm.bucket3-cadence-telemetry-healthy? ci tl ts mt) ci tl ts mt))
  (let ((ma (oracle-next! rng 20)) (bm (if (fx= (oracle-next! rng 10) 0) 0 (fx+ 50 (oracle-next! rng 600))))
        (cm (if (fx= (oracle-next! rng 8) 0) 65000 (fx+ 100 (oracle-next! rng 4000)))))
    (chk! "kont_eq_contention_backoff_total_budget_ms" (qsm.contention-backoff-total-budget-ms ma bm cm) ma bm cm))
  (let ((ba (oracle-next! rng 4)) (ha? (oracle-bool! rng)) (pr (oracle-next! rng 3))
        (rss (fx* 128 (oracle-next! rng 64))) (cap (fx* 256 (oracle-next! rng 24))))
    (chk! "kont_eq_cold_expert_trim_dispatch_mode" (qsm.cold-expert-trim-dispatch-mode ba ha? pr rss cap) ha? ba pr rss cap))
  (let ((ns (oracle-next! rng 96)) (sk (oracle-next! rng 12)) (ep (oracle-next! rng 64)) (urg? (oracle-bool! rng)))
    (chk! "kont_eq_cold_expert_stride_selected_count" (qsm.cold-expert-stride-selected-count ns sk ep urg?) urg? ns sk ep))
  (let ((oo? (oracle-bool! rng)) (ht? (oracle-bool! rng)) (wf? (oracle-bool! rng)) (hd? (oracle-bool! rng))
        (dt? (oracle-bool! rng)) (ns? (oracle-bool! rng)) (l0? (oracle-bool! rng)) (ec? (oracle-bool! rng)))
    (chk! "kont_eq_delimited_gateway_pre_gpu_route" (qsm.delimited-gateway-pre-gpu-route oo? ht? wf? hd? dt? ns? l0? ec?)
          oo? ht? wf? hd? dt? ns? l0? ec?))
  (let* ((r0? (oracle-bool! rng))
         (rawf (bitwise-and (bitwise-ior (oracle-next! rng #x1000000)
                                         (if (oracle-bool! rng) +dag-require-0ulp+ 0)
                                         (if (fx= (oracle-next! rng 3) 0) #x40000000 0)) #xFFFFFFFF))
         (fl (if (fx= (oracle-next! rng 3) 0) rawf (bitwise-and rawf (bitwise-not +dag-fast-only-flags-mask+))))
         (cg (fx* 1024 (oracle-next! rng 1024))) (cm (fx* 1024 (oracle-next! rng 1024))) (cs (fx* 1024 (oracle-next! rng 1024)))
         (m4b (fx+ 1 (oracle-next! rng 64))) (m4d (fx* 64 (oracle-next! rng 32))) (mrb (fx+ 1 (oracle-next! rng 32)))
         (swb (oracle-next! rng 64)) (mpb (oracle-next! rng 64)) (cgb (oracle-next! rng 32))
         (ld0 (scheme-dag-digest-fnv64 fl cg cm cs m4b m4d mrb swb mpb cgb))
         (cd  (dag-desc-compute-digest-fields fl cg cm cs m4b m4d mrb swb mpb cgb))
         (_p  (unless (= ld0 cd) (error "FNV-64 DAG digest drift" ld0 cd fl)))
         (ld  (cond ((fx= (oracle-next! rng 8) 0) 0) ((fx= (oracle-next! rng 8) 0) (bitwise-xor ld0 1)) (else ld0))))
    (chk! "kont_eq_dag_desc_digest_match_admitted"
          (qsm.dag-desc-digest-match-admitted? ld cd fl +dag-known-flags-mask+ +dag-require-0ulp+ +dag-fast-only-flags-mask+ r0?)
          r0? ld cd fl +dag-known-flags-mask+ +dag-require-0ulp+ +dag-fast-only-flags-mask+))
  (let ((sd? (fx= (oracle-next! rng 3) 0)) (sl? (fx= (oracle-next! rng 3) 1)) (pr? (fx= (oracle-next! rng 3) 1))
        (at (oracle-next! rng 3)) (vp (oracle-next! rng 3))
        (pb (if (fx= (oracle-next! rng 6) 0) (oracle-next! rng 5000) (oracle-next! rng 4200)))
        (lb (if (fx= (oracle-next! rng 6) 0) (oracle-next! rng 400) (oracle-next! rng 300))))
    (chk! "kont_eq_worker_tier1_probe_admission" (qsm.worker-tier1-probe-admission sd? sl? pr? at vp pb lb 4096 256)
          sd? sl? pr? at vp pb lb 4096 256))
  (let* ((pt (oracle-next! rng 20)) (pb (oracle-next! rng 4000)) (ps (oracle-next! rng 2000))
         (ca (oracle-next! rng 25)) (cs (oracle-next! rng 25))
         (ct (if (fx= (oracle-next! rng 4) 0) (oracle-next! rng 30) (fx+ ca cs)))
         (cu (oracle-next! rng 26)) (cb (oracle-next! rng 5000)) (csp (oracle-next! rng 3000)))
    (chk! "kont_eq_worker_trim_snapshot_accept" (qsm.worker-trim-snapshot-accept? pt pb ps ct ca cs cu cb csp)
          pt pb ps ct ca cs cu cb csp))
  (let ((tb (oracle-next! rng 64)) (ci (oracle-next! rng 24))
        (tl (if (fx= (oracle-next! rng 6) 0) (fx+ 250 (oracle-next! rng 20)) (oracle-next! rng 32))) (em (oracle-next! rng 128)))
    (chk! "kont_eq_gateway_bucket3_cadence_step" (qsm.gateway-bucket3-cadence-step tb ci tl em) tb ci tl em)))

(register-lean-equivalence-suite! 'trim-gateway-and-dag 11 step-trim-gateway-and-dag-oracle!)

(def trim-gateway-and-dag-oracle-test
  (test-suite "Lean-Scheme C-ABI Oracle: Cold Trim, Gateway & DAG Digest"
    (test-case "11 laws x 10,000 samples match Lean 4 DomainEquivalenceOracle"
      (dock-formal-proof-kernel-capability!)
      (when (or (lean-oracle-available?) (getenv "KONTINUUM_REQUIRE_LEAN_ORACLE" #f))
        (check-lean-equivalence-suite! 'trim-gateway-and-dag 11 step-trim-gateway-and-dag-oracle! 10000)))))
