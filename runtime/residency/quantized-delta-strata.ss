;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Plane-2 Unified Quantized Delta-Strata Morphism & Zero-C BasisOps Gate
;;; (`runtime/residency/quantized-delta-strata.ss`, ADR-0099 REQ-PROF-3 / REQ-DELTA-1..4).
;;;
;;; Strict Zero-C & Plane Separation Guarantee:
;;;   - ZERO `server/` imports (`RUNTIME_IMPORTS_SERVER=0`).
;;;   - ZERO `csrc/ffi-*` imports; proves Day-0 onboarding of new frontier model
;;;     profiles and hot-loaded LoRA (`Delta-Stratum`) with `c_lines_required == 0`.
;;;   - Unifies all 4 metamorphoses of LoRA inside quantized EMMU:
;;;       1. `'quant-recovery`   (SVD low-rank error recovery atop ptq1 / Q2_0_EMMU)
;;;       2. `'task-skill`       (hot-swapped specialist competencies)
;;;       3. `'episodic-ttt`     (context-to-weight distilled fast-weights)
;;;       4. `'rlvr-policy-diff` (live Actor vs Reference COW policy diff)
;;;   - Implements `ExecutableProfileAndDeltaStrataSafety.lean` Theorems 6–10:
;;;       * Inductive Zero-C `BasisOps` completeness (`compileBasisGraphCLines = 0`).
;;;       * Exact `0-ULP` base parity when `scale-bps == 0`.
;;;       * C4 diamond deduplication + cumulative norm cap (`cum + add <= norm-cap-bps`).
;;;       * Mandatory non-zero `emmu_domain_tag` tenant isolation.
;;;       * Atomic shadow VPT bank flip (`W_base` immutable) + GPU QSBR safe reclaim.

(import :clan/poo/object
        (only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate with-completion-fifo-gate)
        :std/sync/atomic)

(export +universal-basis-ops+
        +valid-delta-roles+
        basis-op-known?
        verify-zero-c-basis-graph
        delta-role-valid?
        delta-low-rank-compressed?
        rlvr-single-address-space-savings
        DeltaStratumProto.
        make-delta-stratum
        apply-delta-stratum-i32
        apply-composed-deltas-i32
        dedupe-c4-delta-strata
        DeltaStratumRegistryProto.
        make-delta-stratum-registry)

;; Closed, model-blind Plane-3 mathematical atom basis (`ADR-0089`, `ADR-0099` Thm 6).
(def +universal-basis-ops+
  '(rms-norm-softcap
    rope-yarn
    attn-gqa
    attn-mla
    recurrent-gdn
    conv1d-causal
    fused-swiglu
    fused-geglu
    moe-topk-router
    quant-gemm
    fwht-transform
    sparse-lm-head
    delta-low-rank))

(def +valid-delta-roles+
  '(quant-recovery task-skill episodic-ttt rlvr-policy-diff))

(def (basis-op-known? (op : :symbol)) => :boolean
  (and (memq op +universal-basis-ops+) #t))

(def (delta-role-valid? (role : :symbol)) => :boolean
  (and (memq role +valid-delta-roles+) #t))

;; Inductive Zero-C Onboarding Gate (`ExecutableProfileAndDeltaStrataSafety.lean` Thm 6):
;; Validates that every operator in a model profile's layer graph belongs to
;; `+universal-basis-ops+`. Returns hash with `admitted?`, `c_lines_required` (`0` iff valid),
;; and `unknown_ops` (`'()` iff valid).
(def (verify-zero-c-basis-graph (ops : :list))
  (let lp ((xs ops) (bad '()) (cnt 0))
    (if (null? xs)
      (let ((ok? (null? bad)))
        (hash ("admitted"         ok?)
              ("ops_checked"      cnt)
              ("c_lines_required" (if ok? 0 (* 128 (length bad))))
              ("unknown_ops"      (reverse bad))))
      (let ((op (car xs)))
        (if (and (symbol? op) (basis-op-known? op))
          (lp (cdr xs) bad (+ cnt 1))
          (lp (cdr xs) (cons op bad) (+ cnt 1)))))))

;; Strict low-rank compression bound (`ADR-0099` Thm 10):
;; `2 * rank * (d-in + d-out) < d-in * d-out`.
(def (delta-low-rank-compressed? (rank : :integer) (d-in : :integer) (d-out : :integer)) => :boolean
  (and (> rank 0) (> d-in 0) (> d-out 0)
       (< (* 2 rank (+ d-in d-out)) (* d-in d-out))))

;; RLVR single-address-space COW VRAM savings vs multi-process duplication (`ADR-0098` Thm 8).
(def (rlvr-single-address-space-savings (m-base : :integer) (m-lora : :integer) (m-judge : :integer))
  (let ((single (+ m-base m-lora m-judge))
        (multi  (+ (* 2 m-base) m-judge)))
    (hash ("emmu_single_bytes" single)
          ("multiprocess_bytes" multi)
          ("saved_bytes" (max 0 (- multi single)))
          ("strictly_smaller" (< single multi)))))

;; Open prototype for a Unified Quantized Delta-Stratum morphism (`B * A`).
;; Factor `a-rows`: list of `rank` integer lists each of length `d-in`.
;; Factor `b-rows`: list of `d-out` integer lists each of length `rank`.
(def DeltaStratumProto.
  (.o (:: @ [])
      id: 'unnamed-delta
      role: 'task-skill
      rank: 1
      d-in: 1
      d-out: 1
      scale-bps: 10000
      scale-f32: 1.0
      alpha: 0.0
      norm-bps: 500
      domain-tag: 1
      layer: -1
      target-module: 'any
      dtype: 'f32
      storage-bytes: 0
      a-rows: '()
      b-rows: '()
      a-f32: #f
      b-f32: #f
      parents: '()))

(def (make-delta-stratum did drole drank din dout
                         scale-bps: (sc-bps 10000)
                         scale-f32: (sc-f32 1.0)
                         alpha: (alp 0.0)
                         norm-bps: (nm-bps 500)
                         domain-tag: (dtag 1)
                         layer: (lyr -1)
                         target-module: (tmod 'any)
                         dtype: (dt 'f32)
                         storage-bytes: (sbytes 0)
                         a-rows: (ar '())
                         b-rows: (br '())
                         a-f32: (af #f)
                         b-f32: (bf #f)
                         parents: (pars '()))
  (unless (delta-role-valid? drole)
    (error "make-delta-stratum: invalid Delta-Stratum role" drole))
  (unless (> dtag 0)
    (error "make-delta-stratum: emmu_domain_tag must be strictly positive" dtag))
  (.mix (.o id: did
            role: drole
            rank: drank
            d-in: din
            d-out: dout
            scale-bps: (max 0 sc-bps)
            scale-f32: sc-f32
            alpha: alp
            norm-bps: (max 0 nm-bps)
            domain-tag: dtag
            layer: lyr
            target-module: tmod
            dtype: dt
            storage-bytes: (max 0 sbytes)
            a-rows: ar
            b-rows: br
            a-f32: af
            b-f32: bf
            parents: pars)
        DeltaStratumProto.))

;; Deterministic C4-style preorder deduplication so shared diamond parent deltas
;; (e.g. `QuantRecoveryR16.` inherited by two specialist skills) are applied ONCE!
(def (dedupe-c4-delta-strata (strata : :list))
  (let ((seen (make-hash-table-eq))
        (out  '()))
    (letrec ((visit
               (lambda (st)
                 (let ((sid (.@ st id)))
                   (unless (hash-key? seen sid)
                     (hash-put! seen sid #t)
                     (for-each visit (.@ st parents))
                     (set! out (cons st out)))))))
      (for-each visit strata))
    (reverse out)))

(def (%dot-i32 xs ys)
  (let lp ((a xs) (b ys) (acc 0))
    (if (or (null? a) (null? b))
      acc
      (lp (cdr a) (cdr b) (+ acc (* (car a) (car b)))))))

;; Exact pure-integer low-rank projection residual (`ADR-0099` Thm 7):
;; Computes `base + floor((scale-bps * B * (A * x)) / 10000)`.
;; Strictly returns `base` unchanged (`0-ULP` parity) when `scale-bps == 0`.
(def (apply-delta-stratum-i32 delta base-vec x-vec)
  (let ((sc (.@ delta scale-bps)))
    (if (= sc 0)
      base-vec
      (let* ((ar  (.@ delta a-rows))
             (br  (.@ delta b-rows))
             (ax  (map (lambda (row) (%dot-i32 row x-vec)) ar))
             (bax (map (lambda (row) (%dot-i32 row ax)) br)))
        (map (lambda (b d) (+ b (quotient (* sc d) 10000)))
             base-vec bax)))))

;; Superpose C4-deduplicated chain of Delta-Strata atop quantized base output `base-vec`.
(def (apply-composed-deltas-i32 strata base-vec x-vec)
  (let lp ((xs (dedupe-c4-delta-strata strata)) (acc base-vec))
    (if (null? xs)
      acc
      (lp (cdr xs) (apply-delta-stratum-i32 (car xs) acc x-vec)))))

;; Tenant-isolated, norm-capped, atomic VPT bank-flip & GPU QSBR `Delta-Stratum` registry.
(def DeltaStratumRegistryProto.
  (.o (:: @ [])
      norm-cap-bps: 3000
      base-gen: 1))

(def (make-delta-stratum-registry (ncap-bps : :integer := 3000)
                                  (require-compressed? : :boolean := #t))
  (let ((mu         (make-completion-fifo-gate 'delta-stratum-registry))
        (active-ht  (make-hash-table-eq))  ;; id -> delta
        (retired-ht (make-hash-table-eq))  ;; id -> retire-epoch
        (bank-b     (make-atomic-box 0))
        (base-gen-b (make-atomic-box 1))
        (reclaimed-b (make-atomic-box 0))
        (rejected-norm-b (make-atomic-box 0))
        (rejected-tenant-b (make-atomic-box 0))
        (rejected-qsbr-b (make-atomic-box 0)))
    (let ((domain-norm
            (lambda (dtag)
              (let lp ((ks (hash-keys active-ht)) (acc 0))
                (if (null? ks)
                  acc
                  (let ((d (hash-get active-ht (car ks))))
                    (if (= (.@ d domain-tag) dtag)
                      (lp (cdr ks) (+ acc (.@ d norm-bps)))
                      (lp (cdr ks) acc))))))))
      (.o norm-cap-bps: ncap-bps
          .hot-load!:
            (lambda (delta)
              (with-completion-fifo-gate mu
                (let* ((did   (.@ delta id))
                       (dtag  (.@ delta domain-tag))
                       (old-d (hash-get active-ht did))
                       (comp-ok? (or (not require-compressed?)
                                     (delta-low-rank-compressed?
                                       (.@ delta rank) (.@ delta d-in) (.@ delta d-out)))))
                  (cond
                   ((not (and (integer? dtag) (> dtag 0)))
                    (atomic-box-set! rejected-tenant-b (+ (atomic-box-ref rejected-tenant-b) 1))
                    (values #f 'invalid-domain-tag))
                   ((and old-d (not (= (.@ old-d domain-tag) dtag)))
                    ;; Cross-tenant overwrite of an active delta-ID MUST fail closed.
                    (atomic-box-set! rejected-tenant-b (+ (atomic-box-ref rejected-tenant-b) 1))
                    (values #f 'cross-tenant-id-collision))
                   ((not comp-ok?)
                    (values #f 'not-low-rank-compressed))
                   (else
                    (let* ((cur      (domain-norm dtag))
                           (old-norm (if old-d (.@ old-d norm-bps) 0))
                           (new-tot  (+ (- cur old-norm) (.@ delta norm-bps))))
                      (if (> new-tot ncap-bps)
                        (begin
                          (atomic-box-set! rejected-norm-b (+ (atomic-box-ref rejected-norm-b) 1))
                          (values #f 'norm-cap-exceeded))
                        (begin
                          (hash-put! active-ht did delta)
                          ;; Atomic shadow VPT bank flip; `base-gen-b` (`W_base`) NEVER mutates!
                          (atomic-box-set! bank-b (+ (atomic-box-ref bank-b) 1))
                          (values #t (atomic-box-ref bank-b))))))))))
          .hot-load-batch!:
            ;; All-or-nothing transactional batch load under a single lock:
            ;; ZERO partial deltas leak if ANY entry violates tenant, compression, or norm cap.
            (lambda ((deltas : :list) (req-comp? : :boolean := require-compressed?))
              (with-completion-fifo-gate mu
                (if (null? deltas)
                  (values #t (atomic-box-ref bank-b))
                  (let ((staged-ht (make-hash-table-eq))
                        (dom-deltas (make-hash-table)))
                    (let lp ((xs deltas))
                      (if (null? xs)
                        (let ((over?
                                (let clp ((ds (hash-keys dom-deltas)))
                                  (cond
                                   ((null? ds) #f)
                                   ((> (+ (domain-norm (car ds)) (hash-get dom-deltas (car ds)))
                                       ncap-bps)
                                    #t)
                                   (else (clp (cdr ds)))))))
                          (if over?
                            (begin
                              (atomic-box-set! rejected-norm-b (+ (atomic-box-ref rejected-norm-b) 1))
                              (values #f 'norm-cap-exceeded))
                            (begin
                              (for-each (lambda (d) (hash-put! active-ht (.@ d id) d)) deltas)
                              (atomic-box-set! bank-b (+ (atomic-box-ref bank-b) (length deltas)))
                              (values #t (atomic-box-ref bank-b)))))
                        (let* ((d     (car xs))
                               (did   (.@ d id))
                               (dtag  (.@ d domain-tag))
                               (prev  (or (hash-get staged-ht did) (hash-get active-ht did)))
                               (comp? (or (not req-comp?)
                                          (delta-low-rank-compressed?
                                            (.@ d rank) (.@ d d-in) (.@ d d-out)))))
                          (cond
                           ((not (and (integer? dtag) (> dtag 0)))
                            (atomic-box-set! rejected-tenant-b (+ (atomic-box-ref rejected-tenant-b) 1))
                            (values #f 'invalid-domain-tag))
                           ((and prev (not (= (.@ prev domain-tag) dtag)))
                            (atomic-box-set! rejected-tenant-b (+ (atomic-box-ref rejected-tenant-b) 1))
                            (values #f 'cross-tenant-id-collision))
                           ((not comp?)
                            (values #f 'not-low-rank-compressed))
                           (else
                            (let ((diff (- (.@ d norm-bps) (if prev (.@ prev norm-bps) 0))))
                              (hash-put! staged-ht did d)
                              (hash-put! dom-deltas dtag (+ (or (hash-get dom-deltas dtag) 0) diff))
                              (lp (cdr xs))))))))))))
          .resolve-for-tenant:
            (lambda (req-domain-tag (ids : :list := '()))
              (with-completion-fifo-gate mu
                (if (<= req-domain-tag 0)
                  (begin
                    (atomic-box-set! rejected-tenant-b (+ (atomic-box-ref rejected-tenant-b) 1))
                    (values #f 'invalid-domain-tag))
                  (let ((target-ids (if (null? ids) (hash-keys active-ht) ids)))
                    (let lp ((xs target-ids) (acc '()))
                      (if (null? xs)
                        (values #t (dedupe-c4-delta-strata (reverse acc)))
                        (let ((d (hash-get active-ht (car xs))))
                          (cond
                           ((not d) (lp (cdr xs) acc))
                           ((and (pair? ids) (not (= (.@ d domain-tag) req-domain-tag)))
                            ;; Explicit cross-tenant read MUST fail closed (`ADR-0099` Thm 9)!
                            (atomic-box-set! rejected-tenant-b (+ (atomic-box-ref rejected-tenant-b) 1))
                            (values #f 'cross-tenant-denied))
                           ((= (.@ d domain-tag) req-domain-tag)
                            (lp (cdr xs) (cons d acc)))
                           (else (lp (cdr xs) acc))))))))))
          .hot-swap!:
            ;; Atomically replace `old-id` with `new-delta` in one shadow VPT bank flip,
            ;; retiring `old-id` into QSBR pending queue at `current-epoch`.
            (lambda (old-id new-delta current-epoch)
              (with-completion-fifo-gate mu
                (let* ((old-d  (hash-get active-ht old-id))
                       (new-id (.@ new-delta id))
                       (coll-d (and (not (eq? new-id old-id)) (hash-get active-ht new-id)))
                       (dtag   (.@ new-delta domain-tag))
                       (old-nm (if (and old-d (= (.@ old-d domain-tag) dtag))
                                 (.@ old-d norm-bps)
                                 0))
                       (coll-nm (if (and coll-d (= (.@ coll-d domain-tag) dtag))
                                  (.@ coll-d norm-bps)
                                  0))
                       (cur    (- (domain-norm dtag) old-nm coll-nm))
                       (add    (.@ new-delta norm-bps))
                       (comp-ok? (or (not require-compressed?)
                                     (delta-low-rank-compressed?
                                       (.@ new-delta rank) (.@ new-delta d-in) (.@ new-delta d-out)))))
                  (cond
                   ((not old-d)
                    (values #f 'old-delta-not-found))
                   ((not (= (.@ old-d domain-tag) dtag))
                    (atomic-box-set! rejected-tenant-b (+ (atomic-box-ref rejected-tenant-b) 1))
                    (values #f 'cross-tenant-swap-denied))
                   ((and coll-d (not (= (.@ coll-d domain-tag) dtag)))
                    (atomic-box-set! rejected-tenant-b (+ (atomic-box-ref rejected-tenant-b) 1))
                    (values #f 'cross-tenant-id-collision))
                   ((not comp-ok?)
                    (values #f 'not-low-rank-compressed))
                   ((> (+ cur add) ncap-bps)
                    (atomic-box-set! rejected-norm-b (+ (atomic-box-ref rejected-norm-b) 1))
                    (values #f 'norm-cap-exceeded))
                   (else
                    (hash-remove! active-ht old-id)
                    (hash-put! retired-ht old-id current-epoch)
                    (hash-put! active-ht new-id new-delta)
                    (atomic-box-set! bank-b (+ (atomic-box-ref bank-b) 1))
                    (values #t (atomic-box-ref bank-b)))))))
          .retire!:
            (lambda (did current-epoch)
              (with-completion-fifo-gate mu
                (if (hash-key? active-ht did)
                  (begin
                    (hash-remove! active-ht did)
                    (hash-put! retired-ht did current-epoch)
                    (atomic-box-set! bank-b (+ (atomic-box-ref bank-b) 1))
                    #t)
                  #f)))
          .try-reclaim!:
            (lambda (did gpu-fence-epoch)
              (with-completion-fifo-gate mu
                (let ((rep (hash-get retired-ht did)))
                  (cond
                   ((not (integer? rep)) (values #f 'not-retired))
                   ((<= gpu-fence-epoch rep)
                    ;; Strict GPU QSBR guard: `gpu_fence > retire_epoch` (`ADR-0099` Thm 9).
                    (atomic-box-set! rejected-qsbr-b (+ (atomic-box-ref rejected-qsbr-b) 1))
                    (values #f 'qsbr-fence-pending))
                   (else
                    (hash-remove! retired-ht did)
                    (atomic-box-set! reclaimed-b (+ (atomic-box-ref reclaimed-b) 1))
                    (values #t 'reclaimed))))))
          .snapshot:
            (lambda ()
              (with-completion-fifo-gate mu
                (hash ("active_bank"            (atomic-box-ref bank-b))
                      ("base_weight_generation" (atomic-box-ref base-gen-b))
                      ("active_deltas"          (hash-length active-ht))
                      ("retired_pending"        (hash-length retired-ht))
                      ("reclaimed_total"        (atomic-box-ref reclaimed-b))
                      ("rejected_norm_total"    (atomic-box-ref rejected-norm-b))
                      ("rejected_tenant_total"  (atomic-box-ref rejected-tenant-b))
                      ("rejected_qsbr_total"    (atomic-box-ref rejected-qsbr-b)))))))))
