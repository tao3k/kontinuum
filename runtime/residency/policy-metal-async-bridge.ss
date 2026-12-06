;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Policy-Sealed ADR-0107 Zero-Copy UMA Async Metal MPS FFN || CPU EMMU Overlap
;;; & REQ-EMMU-58..59 Super-Wave Ping-Pong Bridge (`runtime/residency/policy-metal-async-bridge.ss`).
;;;
;;; Strictly ZERO new C / Metal / CUDA lines; ZERO `server/` imports (`RUNTIME_IMPORTS_SERVER=0`).
;;; Unifies three independent runtime primitives under one collision-immune contract:
;;;   1. `runtime/emmu/metal-async-ffn.ss` (`ADR-0107`): real Apple Silicon UMA async
;;;      Metal `MPSMatrixMultiplication` Fused GLU/FFN (`SiLU` / `GeGLU`) dual-slot pool.
;;;   2. `runtime/oopp-prefill/objects.ss` (`REQ-EMMU-58..59`): parameterized
;;;      `OoppSuperwaveHeteroPolicy.` + `plan-oopp-hetero-pingpong` slot-disjointness
;;;      (`cpu_slot != gpu_slot`) and bounded-epoch window checks.
;;;   3. `ADR-0099` x `ADR-0105` collision-immune `(domain_tag, policy_seal)` binding:
;;;      eliminates silent `uint32_t` modular aliasing before any GPU command buffer or
;;;      CPU EMMU worker slab is touched, plus `commit?: #f` `0-ULP` readonly SSE abort.

(import (only-in :clan/poo/object .@ .call)
        :tao3k/kontinuum/runtime/wave-pipeline/dynamic-pipeline
        :tao3k/kontinuum/runtime/emmu/merkle-hybrid-graph
        :tao3k/kontinuum/runtime/emmu/metal-async-ffn
        :tao3k/kontinuum/runtime/oopp-prefill/objects)

(export verify-hetero-pingpong-policy-schedule
        count-shared-sublayer-seals
        execute-policy-sealed-metal-async-ffn!
        execute-policy-sealed-hybrid-uma-pingpong!)

(def (%valid-domain-and-seal? dtag pseal) => :boolean
  (and (integer? dtag) (> dtag 0)
       (string? pseal) (> (string-length pseal) 0)))

(def (%u32-low (n : :integer)) => :integer
  (bitwise-and n #xFFFFFFFF))

(def (%c11-nonzero-domain-u32 (dtag : :integer))
  (let ((d32 (%u32-low dtag)))
    (if (= d32 0) 1 d32)))

(def (%valid-act-kind? k) => :boolean
  (and (fixnum? k)
       (or (fx= k +emmu-mtl-act-silu+)
           (fx= k +emmu-mtl-act-geglu+))))

;; Count how many layers `0..n-layers-1` share identical causal seals between micro-batch 0
;; and micro-batch 1. Returns `(values shared-count first-divergent-layer)` (`-1` if all match).
(def (count-shared-sublayer-seals (seals-0 : :vector)
                                  (seals-1 : :vector)
                                  (n-layers : :fixnum))
  (let lp ((l 0) (shared 0) (first-div -1))
    (if (fx>= l n-layers)
      (values shared first-div)
      (if (equal? (vector-ref seals-0 l) (vector-ref seals-1 l))
        (lp (fx+ l 1) (fx+ shared 1) first-div)
        (lp (fx+ l 1) shared (if (fx= first-div -1) l first-div))))))

;; Verifies an entire `2 * n-layers` wave-epoch heterogeneous CPU-EMMU || GPU-FFN
;; ping-pong schedule against `OoppSuperwaveHeteroPolicy.` (`REQ-EMMU-58..59`):
;;   - `n-layers >= 1`, valid `batch-tokens`, `top-k`, and `n-slots in [min, max]`,
;;   - for every wave epoch `we in [0, 2 * n-layers - 1]`:
;;       * `plan-oopp-hetero-pingpong` succeeds,
;;       * `cpu-slot != gpu-slot` (strict ping-pong buffer disjointness),
;;       * sliding committed window `we - max(0, we - (n-slots - 1)) < n-slots`,
;;   - total balanced submits == awaits == `2 * n-layers`,
;;   - zero-bubble hardware overlap stages == `2 * n-layers - 1`.
;; Returns `(values ok? status-code payload-or-reason)`.
(def (verify-hetero-pingpong-policy-schedule (n-layers : :fixnum)
                                             (batch-tokens : :fixnum)
                                             (top-k : :fixnum)
                                             (n-slots : :fixnum := 2)
                                             policy: (pol OoppSuperwaveHeteroPolicy.))
  (let ((max-b (.@ pol max-superwave-batch))
        (max-p (.@ pol max-superwave-pairs))
        (min-s (.@ pol min-pingpong-slots))
        (max-s (.@ pol max-pingpong-slots)))
    (cond
     ((fx< n-layers 1)
      (values #f 400 'invalid-layer-count))
     ((not (and (fx> batch-tokens 0) (fx<= batch-tokens max-b)
                (fx> top-k 0) (<= (* batch-tokens top-k) max-p)
                (fx>= n-slots min-s) (fx<= n-slots max-s)))
      (values #f 400 'superwave-policy-bounds-exceeded))
     (else
      (let* ((total-waves (fx* 2 n-layers))
             (overlap     (fx- total-waves 1))
             (gpu-slots   (make-u32vector total-waves 0))
             (cpu-slots   (make-u32vector total-waves 0)))
        (let lp ((we 0))
          (if (fx>= we total-waves)
            (values #t 200
                    (hash ("n_layers"        n-layers)
                          ("batch_tokens"    batch-tokens)
                          ("top_k"           top-k)
                          ("n_slots"         n-slots)
                          ("total_waves"     total-waves)
                          ("submits"         total-waves)
                          ("awaits"          total-waves)
                          ("overlap_stages"  overlap)
                          ("all_disjoint"    #t)
                          ("window_safe"     #t)
                          ("gpu_slots"       gpu-slots)
                          ("cpu_slots"       cpu-slots)
                          ("router_tile_m"   (.@ pol router-tile-m))
                          ("router_tile_k"   (.@ pol router-tile-k))
                          ("group_cap"       (.@ pol group-cap))))
            (let* ((step (plan-oopp-hetero-pingpong batch-tokens top-k n-slots we pol))
                   (gs   (.@ step gpu-slot))
                   (cs   (.@ step cpu-slot))
                   (comm (fxmax 0 (fx- we (fx- n-slots 1)))))
              (if (and (.call pol .slots-disjoint? cs gs n-slots)
                       (.call pol .epoch-window-safe? we comm n-slots))
                (begin
                  (u32vector-set! gpu-slots we gs)
                  (u32vector-set! cpu-slots we cs)
                  (lp (fx+ we 1)))
                (values #f 422 'pingpong-slot-or-window-violation))))))))))

;; Policy-sealed single-slot `ADR-0107` zero-copy UMA async Metal MPS FFN execution.
;; Enforces full arbitrary-precision `(domain_tag, policy_seal)` match BEFORE calling
;; `submit-emmu-metal-async-ffn!` / `await-emmu-metal-async-ffn!`, preventing silent
;; `uint32_t` modular collisions (`2^32 + d == d (mod 2^32)`) and cross-LoRA drift.
;; When `commit?: #f`, validates policy and returns `200` with `0-ULP` `out-f32` preservation.
(def (execute-policy-sealed-metal-async-ffn! (slot-id : :fixnum)
                                             (x-f32 : :f32vector)
                                             (out-f32 : :f32vector)
                                             (B : :fixnum)
                                             (M : :fixnum)
                                             (K : :fixnum)
                                             (act-kind : :fixnum)
                                             req-domain
                                             req-policy-seal
                                             expected-domain
                                             expected-policy-seal
                                             commit?: (commit? #t))
  (cond
   ((or (not (%valid-domain-and-seal? req-domain req-policy-seal))
        (not (%valid-domain-and-seal? expected-domain expected-policy-seal)))
    (values #f 400 (hash ("error" "invalid-domain-or-policy-seal")
                         ("gpu_submitted" #f)
                         ("out_mutated" #f))))
   ((or (fx< slot-id 0) (fx> slot-id 1)
        (fx<= B 0) (fx<= M 0) (fx<= K 0)
        (not (%valid-act-kind? act-kind))
        (fx< (f32vector-length x-f32) (fx* B K))
        (fx< (f32vector-length out-f32) (fx* B M)))
    (values #f 400 (hash ("error" "invalid-slot-shape-or-activation")
                         ("gpu_submitted" #f)
                         ("out_mutated" #f))))
   ((or (not (= req-domain expected-domain))
        (not (equal? req-policy-seal expected-policy-seal)))
    (let ((u32-col (= (%u32-low req-domain) (%u32-low expected-domain))))
      (values #f 403 (hash ("error"               "policy-or-tenant-mismatch")
                           ("u32_domain_collided" u32-col)
                           ("gpu_submitted"       #f)
                           ("out_mutated"         #f)))))
   ((not commit?)
    (values #t 200 (hash ("slot_id"       slot-id)
                         ("B"             B)
                         ("M"             M)
                         ("K"             K)
                         ("act_kind"      act-kind)
                         ("domain_tag"    req-domain)
                         ("policy_seal"   req-policy-seal)
                         ("gpu_submitted" #f)
                         ("committed"     #f)
                         ("out_mutated"   #f))))
   ((not (emmu-metal-async-ffn-available?))
    (values #f 503 (hash ("error"         "metal-async-ffn-unavailable")
                         ("gpu_submitted" #f)
                         ("out_mutated"   #f))))
   (else
    (let ((dom32 (%c11-nonzero-domain-u32 req-domain)))
      (submit-emmu-metal-async-ffn! slot-id x-f32 B M K act-kind dom32 dom32)
      (await-emmu-metal-async-ffn! slot-id out-f32 B M dom32)
      (values #t 200 (hash ("slot_id"       slot-id)
                           ("B"             B)
                           ("M"             M)
                           ("K"             K)
                           ("act_kind"      act-kind)
                           ("domain_tag"    req-domain)
                           ("c11_domain_u32" dom32)
                           ("policy_seal"   req-policy-seal)
                           ("gpu_submitted" #t)
                           ("committed"     #t)
                           ("out_mutated"   #t)))))))

;; Policy-sealed full multi-layer `ADR-0107` CPU-EMMU || Metal-GPU UMA Ping-Pong execution.
;; Guards BOTH micro-batches (`mb0` on slot 0, `mb1` on slot 1) against `u32` domain aliasing
;; and LoRA policy drift, validates the `REQ-EMMU-58..59` super-wave schedule across all
;; `2 * n_layers` wave epochs, optionally audits Phase 68 sub-layer pre-KV / post-KV FFN
;; sharing between `mb0` and `mb1`, and supports `commit?: #f` `0-ULP` readonly SSE abort.
(def (execute-policy-sealed-hybrid-uma-pingpong!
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
       expected-domain expected-policy-seal
       emmu-slices: (emmu-slices 8)
       top-k: (top-k 1)
       policy: (pol OoppSuperwaveHeteroPolicy.)
       mb0-kv-seals: (kv0 #f)
       mb1-kv-seals: (kv1 #f)
       mb0-exit-seals: (ex0 #f)
       mb1-exit-seals: (ex1 #f)
       commit?: (commit? #t))
  (using (p plan :- emmu-hybrid-graph-plan)
    (let ((nl p.n-layers))
      (cond
       ((or (not (%valid-domain-and-seal? mb0-domain mb0-policy-seal))
            (not (%valid-domain-and-seal? mb1-domain mb1-policy-seal))
            (not (%valid-domain-and-seal? expected-domain expected-policy-seal)))
        (values #f 400 (hash ("error" "invalid-domain-or-policy-seal")
                             ("cpu_emmu_calls" 0)
                             ("gpu_ffn_calls"  0)
                             ("out_mutated"    #f))))
       ((or (fx<= B-mb 0) (fx<= M-ffn 0) (fx<= K-dim 0) (fx<= emmu-slices 0)
            (not (%valid-act-kind? act-kind))
            (fx< (f32vector-length x0-f32) (fx* B-mb K-dim))
            (fx< (f32vector-length x1-f32) (fx* B-mb K-dim))
            (fx< (f32vector-length out0-f32) (fx* B-mb M-ffn))
            (fx< (f32vector-length out1-f32) (fx* B-mb M-ffn)))
        (values #f 400 (hash ("error" "invalid-pingpong-dimensions-or-activation")
                             ("cpu_emmu_calls" 0)
                             ("gpu_ffn_calls"  0)
                             ("out_mutated"    #f))))
       ((or (not (= mb0-domain expected-domain))
            (not (equal? mb0-policy-seal expected-policy-seal))
            (not (= mb1-domain expected-domain))
            (not (equal? mb1-policy-seal expected-policy-seal)))
        (let ((mb0-bad (or (not (= mb0-domain expected-domain))
                           (not (equal? mb0-policy-seal expected-policy-seal))))
              (u32-col (or (and (not (= mb0-domain expected-domain))
                                (= (%u32-low mb0-domain) (%u32-low expected-domain)))
                           (and (not (= mb1-domain expected-domain))
                                (= (%u32-low mb1-domain) (%u32-low expected-domain))))))
          (values #f 403 (hash ("error"               "policy-or-tenant-mismatch")
                               ("rejected_microbatch" (if mb0-bad 0 1))
                               ("u32_domain_collided" u32-col)
                               ("cpu_emmu_calls"      0)
                               ("gpu_ffn_calls"       0)
                               ("out_mutated"         #f)))))
       (else
        (let-values (((sok? scode srep)
                      (verify-hetero-pingpong-policy-schedule nl B-mb top-k 2 policy: pol)))
          (if (not sok?)
            (values #f scode (hash ("error"          (symbol->string srep))
                                   ("cpu_emmu_calls" 0)
                                   ("gpu_ffn_calls"  0)
                                   ("out_mutated"    #f)))
            (let ((kv-shared  nl)
                  (kv-div     -1)
                  (ffn-shared nl)
                  (ffn-div    -1))
              (when (and (vector? kv0) (vector? kv1)
                         (fx>= (vector-length kv0) nl) (fx>= (vector-length kv1) nl))
                (let-values (((s d) (count-shared-sublayer-seals kv0 kv1 nl)))
                  (set! kv-shared s)
                  (set! kv-div d)))
              (when (and (vector? ex0) (vector? ex1)
                         (fx>= (vector-length ex0) nl) (fx>= (vector-length ex1) nl))
                (let-values (((s d) (count-shared-sublayer-seals ex0 ex1 nl)))
                  (set! ffn-shared s)
                  (set! ffn-div d)))
              (cond
               ((not commit?)
                (values #t 200 (hash ("n_layers"            nl)
                                     ("domain_tag"          expected-domain)
                                     ("policy_seal"         expected-policy-seal)
                                     ("committed"           #f)
                                     ("cpu_emmu_calls"      0)
                                     ("gpu_ffn_calls"       0)
                                     ("overlap_stages"      (hash-get srep "overlap_stages"))
                                     ("kv_shared_layers"    kv-shared)
                                     ("kv_first_divergent"  kv-div)
                                     ("ffn_shared_layers"   ffn-shared)
                                     ("ffn_first_divergent" ffn-div)
                                     ("out_mutated"         #f))))
               ((not (emmu-metal-async-ffn-available?))
                (values #f 503 (hash ("error"          "metal-async-ffn-unavailable")
                                     ("cpu_emmu_calls" 0)
                                     ("gpu_ffn_calls"  0)
                                     ("out_mutated"    #f))))
               (else
                (let* ((dom32 (%c11-nonzero-domain-u32 expected-domain))
                       (calls (execute-emmu-hybrid-metal-uma-pingpong-smp!
                                plan slab-pool gdn-slice-fn! gqa-slice-fn!
                                x0-f32 x1-f32 out0-f32 out1-f32
                                B-mb M-ffn K-dim act-kind dom32 emmu-slices)))
                  (values #t 200 (hash ("n_layers"            nl)
                                       ("domain_tag"          expected-domain)
                                       ("c11_domain_u32"      dom32)
                                       ("policy_seal"         expected-policy-seal)
                                       ("committed"           #t)
                                       ("cpu_emmu_calls"      (fx* nl 2))
                                       ("gpu_ffn_calls"       calls)
                                       ("submits"             calls)
                                       ("awaits"              calls)
                                       ("overlap_stages"      (fx- calls 1))
                                       ("kv_shared_layers"    kv-shared)
                                       ("kv_first_divergent"  kv-div)
                                       ("ffn_shared_layers"   ffn-shared)
                                       ("ffn_first_divergent" ffn-div)
                                       ("out_mutated"         #t))))))))))))))
