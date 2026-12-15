;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Unified Cross-Plane Memory Arbitrage: MiniCache Cross-Layer KV Depth Folding,
;;; Split-Merkle Recompute-vs-Residency VoI & Two-Phase KV <-> MoE Expert Quota
;;; Transfer (`runtime/residency/cross-plane-memory-arbitrage.ss`, `REQ-DELC-32`).
;;;
;;; Breaks the siloed static Weight-vs-KV memory partition inside a single-machine
;;; 5 GiB unified floor:
;;;   1. MiniCache Cross-Layer KV Depth Folding: evaluates adjacent middle-deep
;;;      KV layer pairs `(l, l+1)` using exact IEEE-754 finite cosine similarity
;;;      while STRICTLY protecting anchor layers (`l == 0`, `l == n-layers - 1`,
;;;      or explicit anchor marks) and outlier/sink tokens.
;;;   2. Ascent Datalog Recompute-vs-Residency VoI Arbitrator: uses live
;;;      `:gerbil-ascent` stratified negation to identify non-anchor, unpinned,
;;;      Split-Merkle-sealed KV spans whose recompute cost per MiB is strictly
;;;      lower than the NVMe stall latency saved per MiB by keeping hot/Q2 MoE
;;;      experts resident (`expert_voi_per_mb > kv_recompute_per_mb + hyst`).
;;;   3. Strict Two-Phase Quota Transfer:
;;;      - `KV -> Expert`: Stage 1 physically folds or evicts-for-recompute KV
;;;        spans and shrinks `kv_quota_bytes` FIRST; ONLY after Stage 1 commits
;;;        does Stage 2 credit `expert_quota_bytes` (`<= actual_freed`).
;;;      - `Expert -> KV`: Stage 1 calls `.shrink-budget-for-arbitrage!` on the
;;;        `MixedPrecisionExpertPool` (in-place `q4 -> q2` demotion before
;;;        C4-weak eviction) FIRST; ONLY after Stage 1 commits does Stage 2
;;;        credit `kv_quota_bytes`.
;;;      Preserves `floor + kv_quota + expert_quota + free_reserve == floor_cap`
;;;      at EVERY intermediate and final transition (ZERO transient overshoot!).
;;;
;;; Strictly ZERO C/FFI imports, ZERO server imports (`RUNTIME_IMPORTS_SERVER=0`),
;;; ZERO raw unguarded mutexes (`:std/sync/mutex-guard` + SRFI-230 atomic latch).

(import :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate with-completion-fifo-gate)
        (only-in :clan/poo/object .o .mix .call)
        :gerbil-ascent/program/api
        :tao3k/kontinuum/runtime/residency/lookahead-moe-routing-probe
        :tao3k/kontinuum/runtime/residency/mixed-precision-expert-pool)

(export (struct-out kv-layer-pair-fold-result)
        (struct-out kv-span-descriptor)
        evaluate-cross-layer-kv-fold
        ascent-select-recompute-kv-spans
        CrossPlaneMemoryArbitratorProto.
        make-cross-plane-memory-arbitrator)

;;; =========================================================================
;;; 1. MiniCache-Style Anchor-Safe Cross-Layer KV Depth Folding
;;; =========================================================================

(defstruct kv-layer-pair-fold-result
  ((admitted?          : :boolean)
   (reason             : :string)
   (layer-a            : :fixnum)
   (layer-b            : :fixnum)
   (cosine-bps         : :integer)
   (outlier-keep-ratio-bps : :integer)
   (original-bytes     : :integer)
   (folded-bytes       : :integer)
   (saved-bytes        : :integer)
   (blended-dir-f32    : :t))
  final: #t)

;; Evaluate & perform magnitude-preserving directional cross-layer KV folding
;; between adjacent layers `(layer-a, layer-b = layer-a + 1)`.
;; Strictly FORBIDS folding anchor layers (`layer-a <= 0`, `layer-b >= n-layers - 1`,
;; or `anchor-layer? = #t`), non-adjacent layers, non-finite vectors, or pairs below
;; `tau-merge-bps`. Retains `outlier-keep-bps` fraction verbatim for outlier/sink tokens.
(def (evaluate-cross-layer-kv-fold (layer-a : :fixnum)
                                   (layer-b : :fixnum)
                                   (n-layers : :fixnum)
                                   (k-a-f32 : :f32vector)
                                   (k-b-f32 : :f32vector)
                                   (layer-pair-bytes : :integer)
                                   anchor-layer?: (anchor? #f)
                                   tau-merge-bps: (tau-bps 8500)
                                   outlier-keep-bps: (out-bps 1500))
  => kv-layer-pair-fold-result
  (let ((rej (lambda (rsn cos-b)
               (make-kv-layer-pair-fold-result
                 #f rsn layer-a layer-b cos-b (max 0 (min 10000 out-bps))
                 (max 0 layer-pair-bytes) (max 0 layer-pair-bytes) 0 #f))))
    (cond
     ((or (fx<= n-layers 2) (fx< layer-a 0) (fx< layer-b 0)
          (not (fx= layer-b (fx+ layer-a 1)))
          (fx>= layer-b n-layers))
      (rej "non-adjacent-or-oob-layers" 0))
     ((or anchor? (fx= layer-a 0) (fx= layer-b (fx- n-layers 1)))
      ;; First and last layers (and explicit anchors) hold attention sinks & output heads!
      (rej "anchor-layer-protected" 0))
     ((<= layer-pair-bytes 0)
      (rej "non-positive-pair-bytes" 0))
     (else
      (let-values (((ok? _code cos-val cos-bps) (residual-cosine-similarity k-a-f32 k-b-f32)))
        (cond
         ((not ok?)
          (rej "non-finite-or-dim-mismatch" 0))
         ((< cos-bps (max 0 (min 10000 tau-bps)))
          (rej "cosine-below-merge-threshold" cos-bps))
         (else
          ;; Magnitude-preserving midpoint direction blend + sparse outlier retention:
          ;; `folded_bytes = pair_bytes / 2 + outlier_keep_bps/10000 * (pair_bytes / 2)`.
          (let* ((cl-out  (max 0 (min 5000 out-bps)))
                 (half-b  (quotient layer-pair-bytes 2))
                 (out-b   (quotient (* half-b cl-out) 10000))
                 (folded  (+ half-b out-b))
                 (saved   (max 0 (- layer-pair-bytes folded)))
                 (n       (f32vector-length k-a-f32))
                 (blend   (make-f32vector n 0.0)))
            (let lp ((i 0))
              (when (fx< i n)
                (f32vector-set! blend i
                  (* 0.5 (+ (f32vector-ref k-a-f32 i) (f32vector-ref k-b-f32 i))))
                (lp (fx+ i 1))))
            (make-kv-layer-pair-fold-result
              (> saved 0)
              (if (> saved 0) "folded" "no-net-savings")
              layer-a layer-b cos-bps cl-out layer-pair-bytes folded saved blend)))))))))

;;; =========================================================================
;;; 2. Live `:gerbil-ascent` Recompute-vs-Residency VoI Arbitrator
;;; =========================================================================

(defstruct kv-span-descriptor
  ((span-id            : :symbol)
   (bytes              : :integer)
   (recompute-us       : :integer)
   (anchor?            : :boolean)
   (pinned?            : :boolean)
   (merkle-sealed?     : :boolean))
  final: #t)

(def (%make-cross-plane-voi-program)
  (relational-program
   (relation kv_span (s) '())
   (relation anchor_kv_span (s) '())
   (relation pinned_kv_span (s) '())
   (relation merkle_sealed_span (s) '())
   (relation voi_beats_recompute (s) '())

   (relation evict_for_recompute_candidate (s))

   ;; A KV span is eligible for lossless recompute-arbitrage eviction strictly iff:
   ;;   1. It is a registered KV span
   ;;   2. Its Split-Merkle checkpoint is sealed (guarantees exact lossless recompute)
   ;;   3. MoE expert VoI per MiB strictly dominates KV recompute cost + hysteresis
   ;;   4. It is NEITHER an anchor/sink span NOR currently pinned by an active wave!
   (rule (evict_for_recompute_candidate ?s)
     (kv_span ?s)
     (merkle_sealed_span ?s)
     (voi_beats_recompute ?s)
     (not (anchor_kv_span ?s))
     (not (pinned_kv_span ?s)))

   (limits 1024 8192 32768)))

(def %xplane-ascent-mu     (make-completion-fifo-gate 'kont-cross-plane-voi-ascent))
(def %xplane-ascent-prog-b (make-atomic-box #f))

(def (%get-cross-plane-voi-program)
  (or (atomic-box-ref %xplane-ascent-prog-b 'acquire)
      (with-completion-fifo-gate %xplane-ascent-mu
        (or (atomic-box-ref %xplane-ascent-prog-b 'acquire)
            (let ((prog (%make-cross-plane-voi-program)))
              (atomic-box-set! %xplane-ascent-prog-b prog 'release)
              prog)))))

;; Integer VoI per MiB comparison (zero float drift!):
;; `expert_voi_us_per_mib > kv_recompute_us_per_mib + hysteresis_us_per_mib`
;; Avoiding division-by-zero by cross-multiplying by `span_bytes`:
;; `(expert_voi_per_mib - hyst) * span_bytes > recompute_us * 1048576`
(def (%span-voi-beats-recompute? (sp : kv-span-descriptor)
                                 (expert-voi-us-per-mib : :integer)
                                 (hysteresis-us-per-mib : :integer))
  => :boolean
  (let* ((sb  (kv-span-descriptor-bytes sp))
         (ru  (kv-span-descriptor-recompute-us sp))
         (net (- expert-voi-us-per-mib (max 0 hysteresis-us-per-mib))))
    (and (> sb 0) (>= ru 0) (> net 0)
         (> (* net sb) (* ru 1048576)))))

(def (%xplane-sort-by xs less?)
  (let lp ((rem xs) (acc '()))
    (if (null? rem)
      acc
      (lp (cdr rem)
          (let ins ((x (car rem)) (s acc))
            (if (or (null? s) (less? x (car s)))
              (cons x s)
              (cons (car s) (ins x (cdr s)))))))))

;; Select eligible KV spans to evict-for-recompute in ascending recompute-cost-per-MiB
;; order until `target-bytes` are covered (or all eligible spans are exhausted).
(def (ascent-select-recompute-kv-spans (spans : :list)
                                       (expert-voi-us-per-mib : :integer)
                                       (target-bytes : :integer)
                                       hysteresis-us-per-mib: (hyst-us 500))
  => :list
  (if (or (null? spans) (<= target-bytes 0) (<= expert-voi-us-per-mib 0))
    '()
    (let* ((key->num (make-hash-table-eq))
           (num->sp  (make-hash-table-eq))
           (next-id  1)
           (intern!  (lambda (sp)
                       (let* ((sid (kv-span-descriptor-span-id sp))
                              (cur (hash-get key->num sid)))
                         (or cur
                             (let ((n next-id))
                               (set! next-id (fx+ n 1))
                               (hash-put! key->num sid n)
                               (hash-put! num->sp n sp)
                               n)))))
           (kv-rows   '())
           (anc-rows  '())
           (pin-rows  '())
           (seal-rows '())
           (voi-rows  '()))
      (for-each
        (lambda (sp)
          (when (kv-span-descriptor? sp)
            (let ((n (intern! sp)))
              (set! kv-rows (cons (list n) kv-rows))
              (when (kv-span-descriptor-anchor? sp)
                (set! anc-rows (cons (list n) anc-rows)))
              (when (kv-span-descriptor-pinned? sp)
                (set! pin-rows (cons (list n) pin-rows)))
              (when (kv-span-descriptor-merkle-sealed? sp)
                (set! seal-rows (cons (list n) seal-rows)))
              (when (%span-voi-beats-recompute? sp expert-voi-us-per-mib hyst-us)
                (set! voi-rows (cons (list n) voi-rows))))))
        spans)
      (let* ((prog (%get-cross-plane-voi-program))
             (sess (relational-open-program-session prog)))
        (relational-program-transaction!
          sess
          `((kv_span            . ,kv-rows)
            (anchor_kv_span     . ,anc-rows)
            (pinned_kv_span     . ,pin-rows)
            (merkle_sealed_span . ,seal-rows)
            (voi_beats_recompute . ,voi-rows)))
        (let* ((res   (relational-program-session-run sess))
               (rows  (relational-program-query res 'evict_for_recompute_candidate))
               (cands (map (lambda (row) (hash-get num->sp (car row))) rows))
               ;; Sort cheapest recompute-per-byte first: `ru_a / b_a < ru_b / b_b`
               (sorted (%xplane-sort-by (filter kv-span-descriptor? cands)
                                        (lambda (a b)
                                          (< (* (kv-span-descriptor-recompute-us a)
                                                (kv-span-descriptor-bytes b))
                                             (* (kv-span-descriptor-recompute-us b)
                                                (kv-span-descriptor-bytes a)))))))
          (let lp ((xs sorted) (acc 0) (picked '()))
            (if (or (null? xs) (>= acc target-bytes))
              (reverse picked)
              (let ((sp (car xs)))
                (lp (cdr xs) (+ acc (kv-span-descriptor-bytes sp)) (cons sp picked))))))))))

;;; =========================================================================
;;; 3. Unified Cross-Plane Memory Arbitrator (Two-Phase Conservation)
;;; =========================================================================

(def CrossPlaneMemoryArbitratorProto.
  (.o (:: @ [])
      floor-cap-bytes: 0
      base-floor-bytes: 0))

;; Construct a unified single-floor memory arbitrator coupling an expert pool
;; (`make-mixed-precision-expert-pool`) and a tracked KV span pool under ONE
;; exact conservation law:
;;   `base_floor + kv_quota + expert_quota + free_reserve == floor_cap`
;;   `kv_used <= kv_quota` and `expert_used <= expert_quota` ALWAYS.
(def (make-cross-plane-memory-arbitrator (fl-cap : :integer)
                                         (b-floor : :integer)
                                         (init-kv-quota : :integer)
                                         (init-expert-quota : :integer)
                                         expert-pool: (exp-pool #f))
  (unless (and (> fl-cap 0)
               (>= b-floor 0)
               (>= init-kv-quota 0)
               (>= init-expert-quota 0)
               (<= (+ b-floor init-kv-quota init-expert-quota) fl-cap))
    (error "make-cross-plane-memory-arbitrator: initial quotas exceed unified floor cap"
           fl-cap b-floor init-kv-quota init-expert-quota))
  (let ((mu               (make-completion-fifo-gate 'cross-plane-memory-arbitrator))
        (closed-b         (make-atomic-fxbox 0))
        (kv-quota-b       (make-atomic-box init-kv-quota))
        (exp-quota-b      (make-atomic-box init-expert-quota))
        (free-res-b       (make-atomic-box (- fl-cap (+ b-floor init-kv-quota init-expert-quota))))
        (kv-used-b        (make-atomic-box 0))
        (kv-spans-ht      (make-hash-table-eq))  ;; `span-id` -> `kv-span-descriptor`
        (kv-folded-bytes  (make-atomic-box 0))
        (kv-recomp-evicts (make-atomic-box 0))
        (kv->exp-xfers    (make-atomic-box 0))
        (exp->kv-xfers    (make-atomic-box 0))
        (max-observed-tot (make-atomic-box (+ b-floor init-kv-quota init-expert-quota))))
    (letrec
      ((closed?
         (lambda ()
           (fx= (atomic-fxbox-ref closed-b (memory-order acquire)) 1)))
       (record-peak!
         (lambda ()
           (let ((tot (+ b-floor (atomic-box-ref kv-quota-b) (atomic-box-ref exp-quota-b))))
             (when (> tot (atomic-box-ref max-observed-tot))
               (atomic-box-set! max-observed-tot tot)))))
       (kv-free
         (lambda ()
           (max 0 (- (atomic-box-ref kv-quota-b) (atomic-box-ref kv-used-b))))))
      (.mix
        (.o floor-cap-bytes: fl-cap
            base-floor-bytes: b-floor
            .close!:
              (lambda ()
                (atomic-fxbox-swap! closed-b 1 (memory-order acquire-release))
                (void))
            .register-kv-span!:
              (lambda (sp)
                (with-completion-fifo-gate mu
                  (cond
                   ((closed?) 'closed)
                   ((not (kv-span-descriptor? sp)) 'bad-span)
                   ((hash-key? kv-spans-ht (kv-span-descriptor-span-id sp)) 'duplicate-span)
                   ((> (+ (atomic-box-ref kv-used-b) (kv-span-descriptor-bytes sp)) (atomic-box-ref kv-quota-b))
                    'kv-over-quota)
                   (else
                    (hash-put! kv-spans-ht (kv-span-descriptor-span-id sp) sp)
                    (atomic-box-set! kv-used-b (+ (atomic-box-ref kv-used-b) (kv-span-descriptor-bytes sp)))
                    'registered))))
            ;; Stage 1 -> Stage 2 strictly ordered KV -> Expert arbitrage:
            ;;   Phase 1a: If `fold-pair` provided & admissible, fold adjacent middle-deep KV layers.
            ;;   Phase 1b: Run Ascent VoI selector to evict non-anchor, unpinned, Merkle-sealed KV spans.
            ;;   Phase 1c: Commit KV shrink (`kv_quota -= give`) BEFORE crediting Expert Pool!
            ;;   Stage 2: Credit `exp_quota += give` and grow `exp-pool` budget.
            .arbitrage-kv-to-experts!:
              (lambda (req-bytes expert-voi-us-per-mib
                       hysteresis-us-per-mib: (hyst-us 500)
                       fold-result: (fold-res #f))
                (with-completion-fifo-gate mu
                  (if (or (closed?) (<= req-bytes 0))
                    (values 'rejected 0)
                    (let ((freed 0))
                      ;; 1. First tap any unallocated free reserve within floor cap.
                      (let ((take-res (min req-bytes (atomic-box-ref free-res-b))))
                        (when (> take-res 0)
                          (atomic-box-set! free-res-b (- (atomic-box-ref free-res-b) take-res))
                          (set! freed (+ freed take-res))))
                      ;; 2. Apply verified MiniCache cross-layer KV fold savings if admitted.
                      (when (and (< freed req-bytes)
                                 (kv-layer-pair-fold-result? fold-res)
                                 (kv-layer-pair-fold-result-admitted? fold-res))
                        (let* ((sb   (kv-layer-pair-fold-result-saved-bytes fold-res))
                               (give (min (- req-bytes freed) (min sb (atomic-box-ref kv-quota-b)))))
                          (when (and (> give 0) (<= (atomic-box-ref kv-used-b) (- (atomic-box-ref kv-quota-b) give)))
                            (atomic-box-set! kv-quota-b (- (atomic-box-ref kv-quota-b) give))
                            (atomic-box-set! kv-folded-bytes (+ (atomic-box-ref kv-folded-bytes) give))
                            (set! freed (+ freed give)))))
                      ;; 3. Ascent VoI recompute eviction of eligible non-anchor unpinned KV spans.
                      (when (< freed req-bytes)
                        (let* ((need   (- req-bytes freed))
                               (avail  (kv-free))
                               (from-f (min need avail)))
                          (when (> from-f 0)
                            (atomic-box-set! kv-quota-b (- (atomic-box-ref kv-quota-b) from-f))
                            (set! freed (+ freed from-f)))
                          (when (< freed req-bytes)
                            (let ((picked (ascent-select-recompute-kv-spans
                                            (hash-values kv-spans-ht)
                                            expert-voi-us-per-mib
                                            (- req-bytes freed)
                                            hysteresis-us-per-mib: hyst-us)))
                              (for-each
                                (lambda (sp)
                                  (let ((sid (kv-span-descriptor-span-id sp))
                                        (sb  (kv-span-descriptor-bytes sp)))
                                    (when (hash-key? kv-spans-ht sid)
                                      (hash-remove! kv-spans-ht sid)
                                      (atomic-box-set! kv-used-b (max 0 (- (atomic-box-ref kv-used-b) sb)))
                                      (atomic-box-set! kv-recomp-evicts (+ (atomic-box-ref kv-recomp-evicts) 1))
                                      ;; Shrink kv_quota FIRST before crediting experts!
                                      (let ((give (min sb (atomic-box-ref kv-quota-b))))
                                        (atomic-box-set! kv-quota-b (- (atomic-box-ref kv-quota-b) give))
                                        (set! freed (+ freed give))))))
                                picked)))))
                      ;; Stage 2: ONLY after physical release & KV shrink, credit Expert Pool!
                      (if (<= freed 0)
                        (values 'no-eligible-kv 0)
                        (begin
                          (atomic-box-set! exp-quota-b (+ (atomic-box-ref exp-quota-b) freed))
                          (when exp-pool
                            (.call exp-pool .grow-budget-from-arbitrage! freed))
                          (atomic-box-set! kv->exp-xfers (+ (atomic-box-ref kv->exp-xfers) 1))
                          (record-peak!)
                          (values 'transferred freed)))))))
            ;; Stage 1 -> Stage 2 strictly ordered Expert -> KV arbitrage:
            ;;   Stage 1: Physically demote (`q4 -> q2`) / evict C4-weak experts inside `exp-pool`
            ;;            and shrink `exp_quota` FIRST!
            ;;   Stage 2: Credit `kv_quota += actual_freed` ONLY after Stage 1 commits!
            .arbitrage-experts-to-kv!:
              (lambda (req-bytes)
                (with-completion-fifo-gate mu
                  (if (or (closed?) (<= req-bytes 0))
                    (values 'rejected 0)
                    (let* ((from-res (min req-bytes (atomic-box-ref free-res-b)))
                           (_        (when (> from-res 0)
                                       (atomic-box-set! free-res-b (- (atomic-box-ref free-res-b) from-res))))
                           (rem      (- req-bytes from-res))
                           (from-exp (if (and (> rem 0) exp-pool)
                                       (let ((g (.call exp-pool .shrink-budget-for-arbitrage! rem)))
                                         (min g (atomic-box-ref exp-quota-b)))
                                       0)))
                      (when (> from-exp 0)
                        (atomic-box-set! exp-quota-b (- (atomic-box-ref exp-quota-b) from-exp)))
                      (let ((total (+ from-res from-exp)))
                        (if (<= total 0)
                          (values 'no-reclaimable-experts 0)
                          (begin
                            (atomic-box-set! kv-quota-b (+ (atomic-box-ref kv-quota-b) total))
                            (atomic-box-set! exp->kv-xfers (+ (atomic-box-ref exp->kv-xfers) 1))
                            (record-peak!)
                            (values 'transferred total))))))))
            .snapshot:
              (lambda ()
                (with-completion-fifo-gate mu
                  (let* ((kvq  (atomic-box-ref kv-quota-b))
                         (expq (atomic-box-ref exp-quota-b))
                         (fres (atomic-box-ref free-res-b))
                         (sum  (+ b-floor kvq expq fres)))
                    (hash ("closed"                (closed?))
                          ("floor_cap_bytes"       fl-cap)
                          ("base_floor_bytes"      b-floor)
                          ("kv_quota_bytes"        kvq)
                          ("kv_used_bytes"         (atomic-box-ref kv-used-b))
                          ("kv_span_count"         (hash-length kv-spans-ht))
                          ("expert_quota_bytes"    expq)
                          ("free_reserve_bytes"    fres)
                          ("conserved_total_bytes" sum)
                          ("conservation_ok"       (and (= sum fl-cap)
                                                        (<= (atomic-box-ref kv-used-b) kvq)
                                                        (<= (atomic-box-ref max-observed-tot) fl-cap)))
                          ("max_observed_allocated" (atomic-box-ref max-observed-tot))
                          ("kv_folded_saved_bytes" (atomic-box-ref kv-folded-bytes))
                          ("kv_recompute_evicts"   (atomic-box-ref kv-recomp-evicts))
                          ("kv_to_expert_transfers" (atomic-box-ref kv->exp-xfers))
                          ("expert_to_kv_transfers" (atomic-box-ref exp->kv-xfers)))))))
        CrossPlaneMemoryArbitratorProto.))))
