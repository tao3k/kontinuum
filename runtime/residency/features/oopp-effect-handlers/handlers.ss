;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Zero-If-Else SRFI-226 Algebraic Effect Handlers for OOPP & Quantized
;;; Delta-Strata (`runtime/residency/features/oopp-effect-handlers/handlers.ss`, architectural contract x architectural contract x architectural contract).
;;;
;;; De-leveraging force-multiplier:
;;;   Model forward waves stay 100% pure, topology-blind, and policy-blind —
;;;   they simply `perform!` four declarative algebraic effects:
;;;     1. `'cold-expert-miss`    -> ExFold zero-I/O fold vs Audit0ULP exact load
;;;     2. `'resolve-delta-strata` -> tenant-isolated contract Delta-Stratum / RLVR Actor-vs-Ref
;;;     3. `'stream-prefill-slice` -> Weaver bounded lease & one-shot abort settlement
;;;     4. `'epistemic-alarm`      -> Sink-Collapse hallucination trap abort/escalation
;;;   Swapping execution semantics requires ZERO edits to the wave body and ZERO C lines.

(import (only-in :clan/poo/object .call)
        :tao3k/kontinuum/std/ops/atomic-cell-ops
        :tao3k/kontinuum/runtime/continuation/features/effect-handlers/handlers
        :tao3k/kontinuum/std/lease/moe-exfold-tripath
        :tao3k/kontinuum/runtime/residency/quantized-delta-strata
        :tao3k/kontinuum/runtime/residency/delta-strata-safetensors
        :tao3k/kontinuum/runtime/wave-compiler/dynamic-pipeline
        :tao3k/kontinuum/runtime/wave-compiler/heterogeneous-wave-graph
        :std/sync/atomic)

(export make-exfold-cold-expert-handler
        make-audit-0ulp-cold-expert-handler
        make-delta-strata-resolver-handler
        make-weaver-lease-slice-handler
        make-epistemic-sink-alarm-handler
        with-oopp-effect-policy
        execute-q4k-gemm-with-delta-effects!
        execute-q4k-rlvr-actor-ref-wave!)

;; 1a. OOPP-3 ExFold Tri-Path handler for `'cold-expert-miss`.
;; Payload: `(list layer tok-idx src-exp weight-bps)`.
;; Resumes with `(list path dst-exp eff-weight-bps loss-bps)`.
(def (make-exfold-cold-expert-handler spine-mask hot-expert-ids exfold-tbl
                                      tau-fold-bps: (tau-bps 150)
                                      max-fold-fanin: (max-fi 4))
  (let ((hot-ht   (make-hash-table-eq))
        (fanin-ht (make-hash-table-eq)))
    (for-each (lambda (eid) (hash-put! hot-ht eid #t)) hot-expert-ids)
    (cons 'cold-expert-miss
          (lambda (payload ek)
            (let* ((layer (list-ref payload 0))
                   (tok   (list-ref payload 1))
                   (src   (list-ref payload 2))
                   (wbps  (list-ref payload 3))
                   (prot? (and spine-mask (.call spine-mask .protected? tok))))
              (let-values (((path dst eff-w loss-bps)
                            (classify-single-moe-route
                              layer tok src wbps prot? hot-ht exfold-tbl fanin-ht
                              tau-bps max-fi)))
                (when (eq? path 'exfold-merged)
                  (hash-put! fanin-ht dst (+ (or (hash-get fanin-ht dst) 0) 1)))
                (resume-effect-k! ek (list path dst eff-w loss-bps))))))))

;; 1b. Strict `Audit0ULP` handler for `'cold-expert-miss` (`tau = 0`, zero folding).
(def (make-audit-0ulp-cold-expert-handler hot-expert-ids)
  (let ((hot-ht (make-hash-table-eq)))
    (for-each (lambda (eid) (hash-put! hot-ht eid #t)) hot-expert-ids)
    (cons 'cold-expert-miss
          (lambda (payload ek)
            (let ((src  (list-ref payload 2))
                  (wbps (list-ref payload 3)))
              (resume-effect-k!
                ek
                (if (hash-key? hot-ht src)
                  (list 'gpu-hot src wbps 0)
                  (list 'cold-offload src wbps 10000))))))))

;; 2. Tenant-isolated contract `Delta-Stratum` handler for `'resolve-delta-strata`.
;; Payload: `(list domain-tag delta-id-list)`.
;; Returns deduplicated strata list or aborts fail-closed on cross-tenant denial!
(def (make-delta-strata-resolver-handler reg)
  (cons 'resolve-delta-strata
        (lambda (payload ek)
          (let ((dtag (car payload))
                (ids  (cadr payload)))
            (let-values (((ok? res) (.call reg .resolve-for-tenant dtag ids)))
              (if ok?
                (resume-effect-k! ek res)
                (begin (abort-effect-k! ek) (list 'delta-denied res))))))))

;; 3. Weaver `Speculative-Stream-Prefill` bounded lease handler (`architectural contract` OOPP-4).
;; Payload: micro-slice count `n`. Aborts immediately via one-shot `abort-effect-k!`
;; if `cancelled?-fn` fires or `executed > lease-quota`, settling `billed <= quota`.
(def (make-weaver-lease-slice-handler lease-quota cancelled?-fn settled-box)
  (let ((exec-b (make-atomic-box 0)))
    (cons 'stream-prefill-slice
          (lambda (n ek)
            (let ((cur (atomic-box-ref exec-b)))
              (cond
               ((and (procedure? cancelled?-fn) (cancelled?-fn))
                (let ((billed (min cur lease-quota)))
                  (atomic-box-set! settled-box billed)
                  (abort-effect-k! ek)
                  (list 'lease-cancelled billed)))
               ((> (+ cur n) lease-quota)
                (let ((billed (min cur lease-quota)))
                  (atomic-box-set! settled-box billed)
                  (abort-effect-k! ek)
                  (list 'lease-quota-exceeded billed)))
               (else
                (let ((nxt (atomic-box-update! exec-b (lambda (c) (+ c n)))))
                  (atomic-box-set! settled-box nxt)
                  (resume-effect-k! ek nxt)))))))))

;; 4. Epistemic Attention Sink-Collapse alarm handler (`architectural contract` ATTN-4).
;; Payload: `(list sink-mass-bps threshold-bps)`.
(def (make-epistemic-sink-alarm-handler)
  (cons 'epistemic-alarm
        (lambda (payload ek)
          (let ((sink-bps (car payload))
                (th-bps   (cadr payload)))
            (if (> sink-bps th-bps)
              (begin (abort-effect-k! ek) (list 'sink-collapse-trap sink-bps))
              (resume-effect-k! ek 'ok))))))

;; Declarative zero-if-else policy combinator built directly on `architectural contract`.
(def (with-oopp-effect-policy handlers thunk)
  (with-effect-handlers (apply make-effect-handler-table handlers) thunk))

;; Live Zero-C Coalesced `Q4_K_M` native actor ARM64 I8MM Base GEMM + Per-Row
;; Multi-Tenant Hot-Loaded `Delta-Stratum` Algebraic Effect Dispatch:
;;   - Executes `execute-q4k-gemm-plan-fanout!` ONCE across all `B` requests (reads
;;     quantized `w-q4k-u8` once, never mutating a single base weight byte!).
;;   - `row-specs`: list of `B` pairs `(cons domain-tag delta-id-list)`.
;;     Empty `delta-id-list` skips residual add -> literal `0-ULP` base output.
(def (execute-q4k-gemm-with-delta-effects! (plan : fused-ffn-wave-plan)
                                           (x-f32 : :f32vector)
                                           (w-q4k-u8 : :u8vector)
                                           (out-f32 : :f32vector)
                                           (slab-pool : worker-slab-pool)
                                           (row-specs : :list)
                                           (override-mode : :fixnum := 0))
  (execute-q4k-gemm-plan-fanout! plan x-f32 w-q4k-u8 out-f32 slab-pool override-mode)
  (let lp ((rs row-specs) (b 0))
    (if (null? rs)
      out-f32
      (let* ((spec (car rs))
             (dtag (car spec))
             (ids  (cdr spec)))
        (when (pair? ids)
          (let ((strata (perform! 'resolve-delta-strata (list dtag ids))))
            (apply-composed-deltas-row-f32! strata x-f32 out-f32 b)))
        (lp (cdr rs) (fx+ b 1))))))

;; Single-Base-Pass RLVR Actor vs Reference Dual-Evaluation over REAL C11 `Q4_K_M` I8MM:
;; Executes `W_base * x` ONCE (saving 50% base GEMM FLOPs + 50% weight VRAM!),
;; then applies `ref-ids` (Reference `pi_0`) and `actor-ids` (Actor `pi_t`) via
;; algebraic effect handlers onto separate output buffers.
(def (execute-q4k-rlvr-actor-ref-wave! (plan : fused-ffn-wave-plan)
                                       (x-f32 : :f32vector)
                                       (w-q4k-u8 : :u8vector)
                                       (slab-pool : worker-slab-pool)
                                       reg
                                       (domain-tag : :integer)
                                       (ref-ids : :list)
                                       (actor-ids : :list)
                                       (override-mode : :fixnum := 0))
  (let* ((B       (fused-ffn-wave-plan-batch plan))
         (M       (fused-ffn-wave-plan-rows plan))
         (n       (fx* B M))
         (ref-out (make-f32vector n 0.0))
         (act-out (make-f32vector n 0.0)))
    (execute-q4k-gemm-plan-fanout! plan x-f32 w-q4k-u8 ref-out slab-pool override-mode)
    (subf32vector-move! ref-out 0 n act-out 0)
    (let ((hdl (list (make-delta-strata-resolver-handler reg))))
      (when (pair? ref-ids)
        (with-oopp-effect-policy hdl
          (lambda ()
            (let ((ds (perform! 'resolve-delta-strata (list domain-tag ref-ids))))
              (apply-composed-deltas-batch-f32! ds x-f32 ref-out B)))))
      (when (pair? actor-ids)
        (with-oopp-effect-policy hdl
          (lambda ()
            (let ((ds (perform! 'resolve-delta-strata (list domain-tag actor-ids))))
              (apply-composed-deltas-batch-f32! ds x-f32 act-out B))))))
    (values ref-out act-out)))
