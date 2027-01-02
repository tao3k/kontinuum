;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Policy-Sealed ADR-0107 Zero-Copy UMA Async Metal MPS FFN || CPU EMMU Overlap
;;; & REQ-EMMU-58..59 Super-Wave Ping-Pong Bridge (`runtime/residency/policy-device-async-sync.ss`).
;;;
;;; Strictly ZERO new C / Metal / CUDA lines; ZERO `server/` imports (`RUNTIME_IMPORTS_SERVER=0`).
;;; Unifies three independent runtime primitives under one collision-immune contract:
;;;   1. `runtime/emmu-kv/device-async-ffn.ss` (`ADR-0107`): real Apple Silicon UMA async
;;;      Metal `MPSMatrixMultiplication` Fused GLU/FFN (`SiLU` / `GeGLU`) dual-slot pool.
;;;   2. `runtime/oopp-prefill/objects.ss` (`REQ-EMMU-58..59`): parameterized
;;;      `OoppSuperwaveHeteroPolicy.` + `plan-oopp-hetero-pingpong` slot-disjointness
;;;      (`cpu_slot != gpu_slot`) and bounded-epoch window checks.
;;;   3. `ADR-0099` x `ADR-0105` collision-immune `(domain_tag, policy_seal)` binding:
;;;      eliminates silent `uint32_t` modular aliasing before any GPU command buffer or
;;;      CPU EMMU worker slab is touched, plus `commit?: #f` `0-ULP` readonly SSE abort.

(import (only-in :clan/poo/object .@ .call)
        :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate with-completion-fifo-gate)
        :tao3k/kontinuum/runtime/wave-compiler/dynamic-pipeline
        :tao3k/kontinuum/runtime/emmu-kv/merkle-hybrid-graph
        :tao3k/kontinuum/runtime/emmu-kv/device-async-ffn
        :tao3k/kontinuum/runtime/oopp-prefill/objects
        :tao3k/kontinuum/std/lease/residency-headroom
        (only-in :tao3k/kontinuum/runtime/residency/delta-strata-safetensors
                 apply-composed-deltas-batch-f32!)
        "policy-device-async-plan.ss")

(export verify-hetero-pingpong-policy-schedule
        count-shared-sublayer-seals
        execute-policy-sealed-metal-async-ffn!
        execute-policy-sealed-hybrid-uma-pingpong!
        make-metal-async-slot-lease-table
        close-metal-async-slot-lease-table!
        lease-submit-policy-metal-async-ffn!
        lease-await-policy-metal-async-ffn!
        metal-async-slot-lease-snapshot
        execute-hetero-dual-lora-uma-pingpong!)

;;; ============================================================================
;;; Per-Slot 64-Bit Async Metal UMA Lease Table (``, closing u32 gap)
;;; ============================================================================
;;; Tracks exact arbitrary-precision `(domain_tag, policy_seal, B, M, K, act_kind)`
;;; per async Metal slot (`0` and `1`) under a mutex-guarded linear FSM
;;; (`'idle <-> 'inflight`). Even when two distinct 64-bit tenants whose low 32 bits
;;; collide (`d` on slot 0, `2^32 + d` on slot 1) hold BOTH async GPU slots
;;; concurrently in flight, cross-tenant or cross-policy `await` theft is rejected
;;; fail-closed (`403`, slot stays `'inflight` intact for its rightful owner!).

(defstruct metal-async-slot-lease-rec
  (mtx slots completed-b theft-b failed-b gen-b closed-b)
  final: #t)

(def (%make-idle-slot-entry (gen : :fixnum := 0))
  (hash ("state"       'idle)
        ("lease_gen"   gen)
        ("domain_tag"  0)
        ("c11_u32"     0)
        ("policy_seal" "")
        ("B"           0)
        ("M"           0)
        ("K"           0)
        ("act_kind"    -1)
        ("dry_run"     #f)))

(def (make-metal-async-slot-lease-table)
  (let ((v (make-vector 2 #f)))
    (vector-set! v 0 (%make-idle-slot-entry 0))
    (vector-set! v 1 (%make-idle-slot-entry 0))
    (make-metal-async-slot-lease-rec
      (make-completion-fifo-gate 'metal-async-slot-lease) v
      (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
      (make-atomic-fxbox 0) (make-atomic-fxbox 0))))

(def (%lease-table-closed? (tbl : metal-async-slot-lease-rec)) => :boolean
  (not (fx= (atomic-fxbox-ref (metal-async-slot-lease-rec-closed-b tbl) 'acquire) 0)))

(def (%with-lease-lock tbl thunk)
  (with-completion-fifo-gate (metal-async-slot-lease-rec-mtx tbl)
    (thunk)))

(def (close-metal-async-slot-lease-table! (tbl : metal-async-slot-lease-rec)) => :boolean
  (fx= (atomic-fxbox-compare-and-swap! (metal-async-slot-lease-rec-closed-b tbl) 0 1 'acquire-release) 0))

(def (metal-async-slot-lease-snapshot (tbl : metal-async-slot-lease-rec))
  (%with-lease-lock tbl
    (lambda ()
      (let* ((sv  (metal-async-slot-lease-rec-slots tbl))
             (s0  (hash-copy (vector-ref sv 0)))
             (s1  (hash-copy (vector-ref sv 1)))
             (busy? (lambda (st) (not (eq? st 'idle))))
             (inf (fx+ (if (busy? (hash-get s0 "state")) 1 0)
                       (if (busy? (hash-get s1 "state")) 1 0))))
        (hash ("slot_0"           s0)
              ("slot_1"           s1)
              ("inflight_count"   inf)
              ("closed"           (%lease-table-closed? tbl))
              ("lease_gen"        (atomic-fxbox-ref (metal-async-slot-lease-rec-gen-b tbl) 'acquire))
              ("completed_count"  (atomic-fxbox-ref (metal-async-slot-lease-rec-completed-b tbl) (memory-order acquire)))
              ("failed_awaits"    (atomic-fxbox-ref (metal-async-slot-lease-rec-failed-b tbl) (memory-order acquire)))
              ("theft_rejections" (atomic-fxbox-ref (metal-async-slot-lease-rec-theft-b tbl) (memory-order acquire))))))))

;; Submit a non-blocking async Metal FFN job bound to exact 64-bit `(domain_tag, policy_seal)`.
;; Reserves slot `'idle -> 'submitting` under lock, invokes C11 FFI outside lock so Slot 0/1
;; never head-of-line block each other, and rolls back `'submitting -> 'idle` if FFI throws.
(def (lease-submit-policy-metal-async-ffn! (tbl : metal-async-slot-lease-rec)
                                           (slot-id : :fixnum)
                                           (x-f32 : :f32vector)
                                           (B : :fixnum)
                                           (M : :fixnum)
                                           (K : :fixnum)
                                           (act-kind : :fixnum)
                                           domain-tag
                                           policy-seal
                                           dry-run?: (dry-run? #f))
  (cond
   ((%lease-table-closed? tbl)
    (values #f 503 (hash ("error" "lease-table-closed") ("gpu_submitted" #f))))
   ((or (fx< slot-id 0) (fx> slot-id 1))
    (values #f 400 (hash ("error" "invalid-slot-id") ("gpu_submitted" #f))))
   ((not (%valid-domain-and-seal? domain-tag policy-seal))
    (values #f 400 (hash ("error" "invalid-domain-or-policy-seal") ("gpu_submitted" #f))))
   ((or (fx<= B 0) (fx<= M 0) (fx<= K 0)
        (not (%valid-act-kind? act-kind))
        (fx< (f32vector-length x-f32) (fx* B K)))
    (values #f 400 (hash ("error" "invalid-slot-shape-or-activation") ("gpu_submitted" #f))))
   ((and (not dry-run?) (not (emmu-metal-async-ffn-available?)))
    (values #f 503 (hash ("error" "metal-async-ffn-unavailable") ("gpu_submitted" #f))))
   (else
    (let* ((dom32 (%c11-nonzero-domain-u32 domain-tag))
           (reserved-gen
             (%with-lease-lock tbl
               (lambda ()
                 (let* ((sv  (metal-async-slot-lease-rec-slots tbl))
                        (cur (vector-ref sv slot-id)))
                   (cond
                    ((%lease-table-closed? tbl) 'closed)
                    ((not (eq? (hash-get cur "state") 'idle)) 'busy)
                    (else
                     (let ((gen (fx+ 1 (atomic-fxbox-fetch-add!
                                         (metal-async-slot-lease-rec-gen-b tbl) 1 'acquire-release))))
                       (vector-set! sv slot-id
                                    (hash ("state"       (if dry-run? 'inflight 'submitting))
                                          ("lease_gen"   gen)
                                          ("domain_tag"  domain-tag)
                                          ("c11_u32"     dom32)
                                          ("policy_seal" policy-seal)
                                          ("B"           B)
                                          ("M"           M)
                                          ("K"           K)
                                          ("act_kind"    act-kind)
                                          ("dry_run"     (and dry-run? #t))))
                       gen))))))))
      (cond
       ((eq? reserved-gen 'closed)
        (values #f 503 (hash ("error" "lease-table-closed") ("gpu_submitted" #f))))
       ((eq? reserved-gen 'busy)
        (values #f 409 (hash ("error"          "slot-already-inflight")
                             ("slot_id"        slot-id)
                             ("gpu_submitted"  #f))))
       (else
        (unless dry-run?
          (let ((submitted? #f))
            (unwind-protect
              (begin
                (submit-emmu-metal-async-ffn! slot-id x-f32 B M K act-kind dom32 dom32)
                (set! submitted? #t))
              (%with-lease-lock tbl
                (lambda ()
                  (let* ((sv  (metal-async-slot-lease-rec-slots tbl))
                         (cur (vector-ref sv slot-id)))
                    (when (fx= (hash-get cur "lease_gen") reserved-gen)
                      (if submitted?
                        (hash-put! cur "state" 'inflight)
                        (vector-set! sv slot-id (%make-idle-slot-entry reserved-gen))))))))))
        (values #t 200 (hash ("slot_id"        slot-id)
                             ("state"          'inflight)
                             ("lease_gen"      reserved-gen)
                             ("domain_tag"     domain-tag)
                             ("c11_domain_u32" dom32)
                             ("policy_seal"    policy-seal)
                             ("dry_run"        (and dry-run? #t))
                             ("gpu_submitted"  (not dry-run?))))))))))

;; Await a leased async Metal FFN slot. Rejects premature/duplicate await (`409`), cross-tenant /
;; `u32`-colliding or policy-drifted theft (`403`, leaving slot `'inflight` intact!), and output
;; shape mismatch (`400`, leaving slot `'inflight` intact!). Transitions `'inflight -> 'draining`
;; under lock, releases lock across blocking GPU await so the sibling slot runs concurrently, and
;; guarantees `'draining -> 'idle` cleanup even if GPU await throws.
(def (lease-await-policy-metal-async-ffn! (tbl : metal-async-slot-lease-rec)
                                          (slot-id : :fixnum)
                                          (out-f32 : :f32vector)
                                          (B : :fixnum)
                                          (M : :fixnum)
                                          req-domain
                                          req-policy-seal)
  (cond
   ((or (fx< slot-id 0) (fx> slot-id 1))
    (values #f 400 (hash ("error" "invalid-slot-id") ("out_mutated" #f))))
   ((not (%valid-domain-and-seal? req-domain req-policy-seal))
    (values #f 400 (hash ("error" "invalid-domain-or-policy-seal") ("out_mutated" #f))))
   ((or (fx<= B 0) (fx<= M 0) (fx< (f32vector-length out-f32) (fx* B M)))
    (values #f 400 (hash ("error" "invalid-output-shape") ("out_mutated" #f))))
   (else
    (let-values (((claimed? code payload)
                  (%with-lease-lock tbl
                    (lambda ()
                      (let* ((sv  (metal-async-slot-lease-rec-slots tbl))
                             (cur (vector-ref sv slot-id))
                             (st  (hash-get cur "state")))
                        (cond
                         ((eq? st 'idle)
                          (values #f 409 (hash ("error" "slot-idle") ("slot_id" slot-id) ("out_mutated" #f))))
                         ((not (eq? st 'inflight))
                          (values #f 409 (hash ("error" "slot-busy-or-draining") ("slot_id" slot-id) ("out_mutated" #f))))
                         ((or (not (= req-domain (hash-get cur "domain_tag")))
                              (not (equal? req-policy-seal (hash-get cur "policy_seal"))))
                          (let* ((ldom    (hash-get cur "domain_tag"))
                                 (u32-col (= (%u32-low req-domain) (%u32-low ldom)))
                                 (tb      (metal-async-slot-lease-rec-theft-b tbl)))
                            (atomic-fxbox-fetch-add! tb 1 (memory-order relaxed))
                            (values #f 403 (hash ("error"               "lease-policy-or-tenant-mismatch")
                                                 ("slot_id"             slot-id)
                                                 ("u32_domain_collided" u32-col)
                                                 ("slot_preserved"      #t)
                                                 ("out_mutated"         #f)))))
                         ((or (not (fx= B (hash-get cur "B")))
                              (not (fx= M (hash-get cur "M"))))
                          (values #f 400 (hash ("error"          "lease-shape-mismatch")
                                               ("slot_id"        slot-id)
                                               ("slot_preserved" #t)
                                               ("out_mutated"    #f))))
                         (else
                          (let ((gen   (hash-get cur "lease_gen"))
                                (dry?  (hash-get cur "dry_run"))
                                (dom32 (hash-get cur "c11_u32")))
                            (hash-put! cur "state" 'draining)
                            (values #t 200 (vector gen dry? dom32))))))))))
      (if (not claimed?)
        (values #f code payload)
        (let ((gen   (vector-ref payload 0))
              (dry?  (vector-ref payload 1))
              (dom32 (vector-ref payload 2))
              (ok?   #f))
          (unwind-protect
            (begin
              (unless dry?
                (await-emmu-metal-async-ffn! slot-id out-f32 B M dom32))
              (set! ok? #t))
            (%with-lease-lock tbl
              (lambda ()
                (let* ((sv  (metal-async-slot-lease-rec-slots tbl))
                       (cur (vector-ref sv slot-id)))
                  (when (fx= (hash-get cur "lease_gen") gen)
                    (vector-set! sv slot-id (%make-idle-slot-entry gen)))
                  (if ok?
                    (atomic-fxbox-fetch-add! (metal-async-slot-lease-rec-completed-b tbl) 1 (memory-order relaxed))
                    (atomic-fxbox-fetch-add! (metal-async-slot-lease-rec-failed-b tbl) 1 (memory-order relaxed)))))))
          (values #t 200 (hash ("slot_id"       slot-id)
                               ("state"         'idle)
                               ("lease_gen"     gen)
                               ("domain_tag"    req-domain)
                               ("policy_seal"   req-policy-seal)
                               ("dry_run"       dry?)
                               ("out_mutated"   (not dry?))))))))))

(def (%validate-pingpong-deltas (deltas : :list) (mb-idx : :fixnum)
                                expected-domain (K-dim : :fixnum) (M-ffn : :fixnum))
  (let ((exp-u32 (%u32-low expected-domain)))
    (let lp ((xs deltas))
      (if (null? xs)
        (values #t 200 #f)
        (let* ((d    (car xs))
               (dtag (.@ d domain-tag))
               (din  (.@ d d-in))
               (dout (.@ d d-out)))
          (cond
           ((not (and (integer? dtag) (> dtag 0)))
            (values #f 400 (hash ("error"               "invalid-delta-stratum-domain")
                                 ("rejected_microbatch" mb-idx)
                                 ("cpu_emmu_calls"      0)
                                 ("gpu_ffn_calls"       0)
                                 ("out_mutated"         #f))))
           ((not (= dtag expected-domain))
            (values #f 403 (hash ("error"               "delta-stratum-tenant-mismatch")
                                 ("rejected_microbatch" mb-idx)
                                 ("delta_id"            (.@ d id))
                                 ("u32_domain_collided" (= (%u32-low dtag) exp-u32))
                                 ("cpu_emmu_calls"      0)
                                 ("gpu_ffn_calls"       0)
                                 ("out_mutated"         #f))))
           ((not (and (fx= din K-dim) (fx= dout M-ffn)))
            (values #f 400 (hash ("error"               "delta-stratum-shape-mismatch")
                                 ("rejected_microbatch" mb-idx)
                                 ("delta_id"            (.@ d id))
                                 ("expected_d_in"       K-dim)
                                 ("expected_d_out"      M-ffn)
                                 ("actual_d_in"         din)
                                 ("actual_d_out"        dout)
                                 ("cpu_emmu_calls"      0)
                                 ("gpu_ffn_calls"       0)
                                 ("out_mutated"         #f))))
           (else (lp (cdr xs)))))))))

;;; ============================================================================
;;; Heterogeneous Same-Tenant Dual-LoRA Post-KV UMA Ping-Pong (`..71`)
;;; ============================================================================
;;; Co-batches two micro-batches (`mb0` on slot 0, `mb1` on slot 1) owned by the SAME
;;; tenant `expected-domain` with INDEPENDENT LoRA policy seals (`mb0-expected-seal`,
;;; `mb1-expected-seal`), enabling e.g. RLVR `actor` || `ref` post-KV FFN LoRA ping-pong
;;; over shared shallow backbone KV! When `mb0-deltas:` / `mb1-deltas:` are supplied,
;;; validates tenant & `(K-dim, M-ffn)` shapes fail-closed BEFORE launching Metal GPU
;;; and applies each micro-batch's independent C4-deduped low-rank `B @ (A @ x)` residual
;;; immediately after the shared GPU backbone FFN completes.
(def (execute-hetero-dual-lora-uma-pingpong!
       (plan : emmu-hybrid-graph-plan)
       (slab-pool : worker-slab-pool)
       (gdn-slice-fn! : :procedure)
       (gqa-slice-fn! : :procedure)
       (x0-f32 : :f32vector)
       (x1-f32 : :f32vector)
       (out0-f32 : :f32vector)
       (out1-f32 : :f32vector)
       (B-mb : :fixnum)
       (M-ffn : :fixnum)
       (K-dim : :fixnum)
       (act-kind : :fixnum)
       mb0-domain mb0-policy-seal
       mb1-domain mb1-policy-seal
       expected-domain mb0-expected-seal mb1-expected-seal
       emmu-slices: (emmu-slices 8)
       top-k: (top-k 1)
       policy: (pol OoppSuperwaveHeteroPolicy.)
       mb0-kv-seals: (kv0 #f)
       mb1-kv-seals: (kv1 #f)
       mb0-exit-seals: (ex0 #f)
       mb1-exit-seals: (ex1 #f)
       mb0-deltas: (d0-list '())
       mb1-deltas: (d1-list '())
       require-shared-kv?: (req-kv? #f)
       min-shared-kv-layers: (min-kv 1)
       cpu-e-core-us: (cpu-us #f)
       gpu-ffn-us: (gpu-us #f)
       tdp-policy: (tdp-pol DesktopEfficiencyTdpPolicy.)
       commit?: (commit? #t))
  (using (p plan :- emmu-hybrid-graph-plan)
    (let ((nl p.n-layers))
      (cond
       ((or (not (%valid-domain-and-seal? mb0-domain mb0-policy-seal))
            (not (%valid-domain-and-seal? mb1-domain mb1-policy-seal))
            (not (%valid-domain-and-seal? expected-domain mb0-expected-seal))
            (not (%valid-domain-and-seal? expected-domain mb1-expected-seal)))
        (values #f 400 (hash ("error" "invalid-domain-or-policy-seal")
                             ("cpu_emmu_calls" 0) ("gpu_ffn_calls" 0) ("out_mutated" #f))))
       ((or (fx<= B-mb 0) (fx<= M-ffn 0) (fx<= K-dim 0) (fx<= emmu-slices 0)
            (not (%valid-act-kind? act-kind))
            (fx< (f32vector-length x0-f32) (fx* B-mb K-dim))
            (fx< (f32vector-length x1-f32) (fx* B-mb K-dim))
            (fx< (f32vector-length out0-f32) (fx* B-mb M-ffn))
            (fx< (f32vector-length out1-f32) (fx* B-mb M-ffn)))
        (values #f 400 (hash ("error" "invalid-pingpong-dimensions-or-activation")
                             ("cpu_emmu_calls" 0) ("gpu_ffn_calls" 0) ("out_mutated" #f))))
       ((or (not (= mb0-domain expected-domain))
            (not (= mb1-domain expected-domain))
            (not (equal? mb0-policy-seal mb0-expected-seal))
            (not (equal? mb1-policy-seal mb1-expected-seal)))
        (let ((mb0-bad (or (not (= mb0-domain expected-domain))
                           (not (equal? mb0-policy-seal mb0-expected-seal))))
              (u32-col (or (and (not (= mb0-domain expected-domain))
                                (= (%u32-low mb0-domain) (%u32-low expected-domain)))
                           (and (not (= mb1-domain expected-domain))
                                (= (%u32-low mb1-domain) (%u32-low expected-domain))))))
          (values #f 403 (hash ("error"               "dual-lora-policy-or-tenant-mismatch")
                               ("rejected_microbatch" (if mb0-bad 0 1))
                               ("u32_domain_collided" u32-col)
                               ("cpu_emmu_calls"      0)
                               ("gpu_ffn_calls"       0)
                               ("out_mutated"         #f)))))
       (else
        (let-values (((sok? scode srep)
                      (verify-hetero-pingpong-policy-schedule nl B-mb top-k 2 policy: pol)))
          (if (not sok?)
            (values #f scode (hash ("error" (symbol->string srep))
                                   ("cpu_emmu_calls" 0) ("gpu_ffn_calls" 0) ("out_mutated" #f)))
            (let ((kv-shared  0)
                  (kv-div     -1)
                  (ffn-shared 0)
                  (ffn-div    -1)
                  (has-kv?    (and (vector? kv0) (vector? kv1)
                                   (fx>= (vector-length kv0) nl) (fx>= (vector-length kv1) nl)))
                  (has-ex?    (and (vector? ex0) (vector? ex1)
                                   (fx>= (vector-length ex0) nl) (fx>= (vector-length ex1) nl)))
                  (distinct?  (not (equal? mb0-expected-seal mb1-expected-seal))))
              (if has-kv?
                (let-values (((s d) (count-shared-sublayer-seals kv0 kv1 nl)))
                  (set! kv-shared s) (set! kv-div d))
                (when (not distinct?) (set! kv-shared nl)))
              (if has-ex?
                (let-values (((s d) (count-shared-sublayer-seals ex0 ex1 nl)))
                  (set! ffn-shared s) (set! ffn-div d))
                (when (not distinct?) (set! ffn-shared nl)))
              (cond
               ((and req-kv? (or (not has-kv?) (fx< kv-shared min-kv)))
                (values #f 409 (hash ("error"                "insufficient-shared-kv-layers")
                                     ("kv_shared_layers"     kv-shared)
                                     ("min_shared_kv_layers" min-kv)
                                     ("cpu_emmu_calls"       0)
                                     ("gpu_ffn_calls"        0)
                                     ("out_mutated"          #f))))
               ((and (integer? cpu-us) (integer? gpu-us)
                     (not (.call TdpPowerEnvelopePolicy. .tdp-safe? tdp-pol)))
                (values #f 422 (hash ("error" "tdp-power-envelope-violated")
                                     ("cpu_emmu_calls" 0) ("gpu_ffn_calls" 0) ("out_mutated" #f))))
               (else
                (let-values (((d0-ok? d0-code d0-rep)
                              (%validate-pingpong-deltas d0-list 0 expected-domain K-dim M-ffn)))
                  (if (not d0-ok?)
                    (values #f d0-code d0-rep)
                    (let-values (((d1-ok? d1-code d1-rep)
                                  (%validate-pingpong-deltas d1-list 1 expected-domain K-dim M-ffn)))
                      (if (not d1-ok?)
                        (values #f d1-code d1-rep)
                        (let ((qos (if (and (fixnum? cpu-us) (fixnum? gpu-us))
                                     (select-tdp-paced-qos-tier cpu-us gpu-us tdp-pol)
                                     'unspecified))
                              (post-kv-co? (and distinct? has-kv? has-ex? (fx> kv-shared ffn-shared)))
                              (d0-cnt (length d0-list))
                              (d1-cnt (length d1-list)))
                          (cond
                           ((not commit?)
                            (values #t 200 (hash ("n_layers"              nl)
                                                 ("domain_tag"            expected-domain)
                                                 ("mb0_policy_seal"       mb0-expected-seal)
                                                 ("mb1_policy_seal"       mb1-expected-seal)
                                                 ("dual_lora_distinct"    distinct?)
                                                 ("post_kv_co_batched"    post-kv-co?)
                                                 ("kv_shared_layers"      kv-shared)
                                                 ("kv_first_divergent"    kv-div)
                                                 ("ffn_shared_layers"     ffn-shared)
                                                 ("ffn_first_divergent"   ffn-div)
                                                 ("mb0_delta_count"       d0-cnt)
                                                 ("mb1_delta_count"       d1-cnt)
                                                 ("lora_residuals_applied" #f)
                                                 ("tdp_qos_tier"          qos)
                                                 ("overlap_stages"        (hash-get srep "overlap_stages"))
                                                 ("committed"             #f)
                                                 ("cpu_emmu_calls"        0)
                                                 ("gpu_ffn_calls"         0)
                                                 ("out_mutated"           #f))))
                           ((not (emmu-metal-async-ffn-available?))
                            (values #f 503 (hash ("error" "metal-async-ffn-unavailable")
                                                 ("cpu_emmu_calls" 0) ("gpu_ffn_calls" 0) ("out_mutated" #f))))
                           (else
                            (let* ((dom32 (%c11-nonzero-domain-u32 expected-domain))
                                   (calls (execute-emmu-hybrid-metal-uma-pingpong-fanout!
                                            plan slab-pool gdn-slice-fn! gqa-slice-fn!
                                            x0-f32 x1-f32 out0-f32 out1-f32
                                            B-mb M-ffn K-dim act-kind dom32 emmu-slices)))
                              (when (pair? d0-list)
                                (apply-composed-deltas-batch-f32! d0-list x0-f32 out0-f32 B-mb))
                              (when (pair? d1-list)
                                (apply-composed-deltas-batch-f32! d1-list x1-f32 out1-f32 B-mb))
                              (values #t 200 (hash ("n_layers"              nl)
                                                   ("domain_tag"            expected-domain)
                                                   ("c11_domain_u32"        dom32)
                                                   ("mb0_policy_seal"       mb0-expected-seal)
                                                   ("mb1_policy_seal"       mb1-expected-seal)
                                                   ("dual_lora_distinct"    distinct?)
                                                   ("post_kv_co_batched"    post-kv-co?)
                                                   ("kv_shared_layers"      kv-shared)
                                                   ("kv_first_divergent"    kv-div)
                                                   ("ffn_shared_layers"     ffn-shared)
                                                   ("ffn_first_divergent"   ffn-div)
                                                   ("mb0_delta_count"       d0-cnt)
                                                   ("mb1_delta_count"       d1-cnt)
                                                   ("lora_residuals_applied" (or (pair? d0-list) (pair? d1-list)))
                                                   ("tdp_qos_tier"          qos)
                                                   ("committed"             #t)
                                                   ("cpu_emmu_calls"        (fx* nl 2))
                                                   ("gpu_ffn_calls"         calls)
                                                   ("submits"               calls)
                                                   ("awaits"                calls)
                                                   ("overlap_stages"        (fx- calls 1))
                                                   ("out_mutated"           #t)))))))))))))))))))))
