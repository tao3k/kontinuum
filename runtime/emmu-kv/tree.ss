;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure-Scheme EMMU-KV Graph Tree Engine & Stateless Hardware Actuator Driver
;;; (`runtime/emmu-kv/tree.ss`).
;;;
;;; Replaces all purged C tree/batch control files completely in Scheme:
;;;   - Strict topological DAG validation (`parent[0] = -1`, `0 <= parent[i] < i`)
;;;   - `:gerbil-ascent` 64-bit ancestor bitmask adoption & cross-check
;;;   - Deepest root-to-leaf chain projection for recurrent-hybrid (GDN/PLE) models
;;;   - Zero-allocation little-endian 1120-byte GPU POD wire packing (Lean Thm 16)
;;;   - Exact greedy path selection & strictly monotonic KV compaction plan
;;;     (`acc_nodes[i] >= i`, Lean Thm 6)
;;;   - Pure-Scheme orchestration of stateless async Metal CB tickets (`continuation-batch.ss`,
;;;     `compact-kv-plan`, `set-pos`, `recur-snapshot/restore/replay`) and
;;;     reduced-K self-drafting.

(import :tao3k/kontinuum/runtime/emmu-kv/types)

(export
  make-emmu-kv-tree
  emmu-kv-tree-reset!
  emmu-kv-tree-set-causal-experts!
  emmu-kv-pack-plan-u8!
  emmu-kv-stage-tree!
  emmu-kv-commit-greedy-path!
  emmu-kv-verify-tree-on-actuator!
  emmu-kv-self-draft-on-actuator!)

;; -------------------------------------------------------------------------
;; 1. Zero-Allocation Little-Endian POD Packers (Lean Theorem 16: 1120 bytes)
;; -------------------------------------------------------------------------

(def (%u8-put-u32-le! (u : :u8vector) (off : :fixnum) (v : :integer))
  (u8vector-set! u off          (bitwise-and v #xFF))
  (u8vector-set! u (fx+ off 1)  (bitwise-and (arithmetic-shift v -8)  #xFF))
  (u8vector-set! u (fx+ off 2)  (bitwise-and (arithmetic-shift v -16) #xFF))
  (u8vector-set! u (fx+ off 3)  (bitwise-and (arithmetic-shift v -24) #xFF)))

(def (%u8-put-u64-le! (u : :u8vector) (off : :fixnum) (v : :integer))
  (%u8-put-u32-le! u off         (bitwise-and v #xFFFFFFFF))
  (%u8-put-u32-le! u (fx+ off 4) (bitwise-and (arithmetic-shift v -32) #xFFFFFFFF)))

(def (make-emmu-kv-tree (max-seq : :fixnum := 2048)) => emmu-kv-tree-state
  (make-emmu-kv-tree-state
   (if (fx> max-seq 0) max-seq 2048)
   0
   0
   #t
   0
   (make-s32vector +emmu-kv-max-nodes+ 0)
   (make-s32vector +emmu-kv-max-nodes+ -1)
   (make-u64vector +emmu-kv-max-nodes+ 0)
   (make-u32vector +emmu-kv-max-nodes+ 0)
   (make-u32vector +emmu-kv-max-nodes+ 0)
   (make-s32vector +emmu-kv-max-nodes+ 0)
   (make-u64vector +emmu-kv-expert-words+ 0)
   #f
   0
   (make-u8vector +emmu-kv-plan-bytes+ 0)
   0 0 0 0 0))

(def (emmu-kv-tree-reset! (st : emmu-kv-tree-state))
  (set! (emmu-kv-tree-state-spine-len st) 0)
  (set! (emmu-kv-tree-state-is-chain? st) #t)
  (set! (emmu-kv-tree-state-eff-n st) 0)
  (u8vector-fill! (emmu-kv-tree-state-plan-u8 st) 0)
  st)

(def (emmu-kv-tree-set-causal-experts! (st : emmu-kv-tree-state)
                                       mask-u64-8
                                       (active? : :boolean)
                                       (budget : :fixnum))
  (let ((dst (emmu-kv-tree-state-causal-expert-mask st)))
    (do ((w 0 (fx+ w 1))) ((fx= w +emmu-kv-expert-words+))
      (u64vector-set! dst w
        (if (and mask-u64-8 (fx< w (u64vector-length mask-u64-8)))
          (u64vector-ref mask-u64-8 w)
          0))))
  (set! (emmu-kv-tree-state-causal-mask-active? st) (and active? #t))
  (set! (emmu-kv-tree-state-expert-budget st) (fxmax 0 budget))
  st)

;; Pack current Scheme tree state into the 1120-byte GPU POD wire buffer (`plan-u8`).
(def (emmu-kv-pack-plan-u8! (st : emmu-kv-tree-state)
                            (spine-pos0 : :fixnum)
                            (n-acc : :fixnum := 0))
  (let ((u    (emmu-kv-tree-state-plan-u8 st))
        (am   (emmu-kv-tree-state-ancestor-masks st))
        (dp   (emmu-kv-tree-state-depths st))
        (ac   (emmu-kv-tree-state-acc-nodes st))
        (cm   (emmu-kv-tree-state-causal-expert-mask st))
        (effn (emmu-kv-tree-state-eff-n st)))
    (u8vector-fill! u 0)
    (do ((i 0 (fx+ i 1))) ((fx= i effn))
      (%u8-put-u64-le! u (fx+ +emmu-kv-off-ancestor+ (fx* i 8)) (u64vector-ref am i))
      (%u8-put-u32-le! u (fx+ +emmu-kv-off-depth+    (fx* i 4)) (u32vector-ref dp i)))
    (do ((i 0 (fx+ i 1))) ((fx= i n-acc))
      (%u8-put-u32-le! u (fx+ +emmu-kv-off-acc+ (fx* i 4)) (u32vector-ref ac i)))
    (%u8-put-u32-le! u +emmu-kv-off-is-tree+       (if (emmu-kv-tree-state-is-chain? st) 0 1))
    (%u8-put-u32-le! u +emmu-kv-off-n-acc+         n-acc)
    (%u8-put-u32-le! u +emmu-kv-off-spine-pos0+    spine-pos0)
    (%u8-put-u32-le! u +emmu-kv-off-n-nodes+       effn)
    (do ((w 0 (fx+ w 1))) ((fx= w +emmu-kv-expert-words+))
      (%u8-put-u64-le! u (fx+ +emmu-kv-off-causal-mask+ (fx* w 8)) (u64vector-ref cm w)))
    (%u8-put-u32-le! u +emmu-kv-off-causal-active+ (if (emmu-kv-tree-state-causal-mask-active? st) 1 0))
    (%u8-put-u32-le! u +emmu-kv-off-expert-budget+ (emmu-kv-tree-state-expert-budget st))
    (%u8-put-u32-le! u +emmu-kv-off-compress-mode+ (emmu-kv-tree-state-kv-compress-mode st))
    (%u8-put-u32-le! u +emmu-kv-off-reserved+      0)
    u))

;; -------------------------------------------------------------------------
;; 2. Pure-Scheme EMMU-KV Graph Tree Staging & Greedy Commit / Compaction
;; -------------------------------------------------------------------------

;; Stage a speculative tree (or linear chain) over `spine-pos`.
;; Returns `#t` on success or `#f` on invalid DAG / bounds (fail-closed!).
(def (emmu-kv-stage-tree! (st : emmu-kv-tree-state)
                          (spine-pos : :fixnum)
                          tokens-s32
                          parents-s32
                          (n-nodes : :fixnum)
                          (ascent-masks-opt #f)
                          (recurrent-only? #f))
  (if (or (fx<= n-nodes 0)
          (fx> n-nodes +emmu-kv-max-nodes+)
          (fx>= (fx+ spine-pos n-nodes) (emmu-kv-tree-state-max-seq st))
          (not (fx= (s32vector-ref parents-s32 0) -1)))
    #f
    (let* ((eff-toks (emmu-kv-tree-state-eff-tokens st))
           (eff-pars (emmu-kv-tree-state-eff-parents st))
           (amasks   (emmu-kv-tree-state-ancestor-masks st))
           (depths   (emmu-kv-tree-state-depths st))
           (chain?   #t)
           (valid?   #t))
      ;; 1. Strict DAG check (`parent[i] < i`) & depth calculation
      (u32vector-set! depths 0 0)
      (let lp ((i 1))
        (when (and valid? (fx< i n-nodes))
          (let ((p (s32vector-ref parents-s32 i)))
            (if (or (fx< p 0) (fx>= p i))
              (set! valid? #f)
              (begin
                (unless (fx= p (fx- i 1)) (set! chain? #f))
                (u32vector-set! depths i (fx+ (u32vector-ref depths p) 1))
                (lp (fx+ i 1)))))))
      (if (not valid?)
        #f
        (begin
          ;; 2. Project deepest root-to-leaf chain for recurrent-hybrid (GDN/PLE) models
          (if (and recurrent-only? (not chain?))
            (let ((deepest 0) (best-d 0))
              (do ((i 1 (fx+ i 1))) ((fx= i n-nodes))
                (let ((d (u32vector-ref depths i)))
                  (when (fx> d best-d) (set! best-d d) (set! deepest i))))
              (let ((path (let walk ((cur deepest) (acc '()))
                            (if (fx< cur 0) acc
                                (walk (s32vector-ref parents-s32 cur) (cons cur acc))))))
                (let ((plen (length path)))
                  (let fill ((xs path) (k 0))
                    (when (pair? xs)
                      (s32vector-set! eff-toks k (s32vector-ref tokens-s32 (car xs)))
                      (s32vector-set! eff-pars k (fx- k 1))
                      (u32vector-set! depths k k)
                      (u64vector-set! amasks k (- (arithmetic-shift 1 (fx+ k 1)) 1))
                      (fill (cdr xs) (fx+ k 1))))
                  (set! (emmu-kv-tree-state-eff-n st) plen)
                  (set! (emmu-kv-tree-state-is-chain? st) #t))))
            ;; Pure KV tree (or already-linear chain): adopt & cross-check ASCENT masks!
            (let ((mask-ok? #t))
              (do ((i 0 (fx+ i 1))) ((fx= i n-nodes))
                (let* ((p (s32vector-ref parents-s32 i))
                       (self-bit (arithmetic-shift 1 i))
                       (computed (if (fx= i 0) 1 (bitwise-ior (u64vector-ref amasks p) self-bit))))
                  (s32vector-set! eff-toks i (s32vector-ref tokens-s32 i))
                  (s32vector-set! eff-pars i p)
                  (if (and ascent-masks-opt (fx< i (u64vector-length ascent-masks-opt)))
                    (let ((am (u64vector-ref ascent-masks-opt i)))
                      ;; Fail-closed cross-check: root bit 0 & self bit i must be set, no forward bits!
                      (if (or (zero? (bitwise-and am 1))
                              (zero? (bitwise-and am self-bit))
                              (not (zero? (arithmetic-shift am (fx- (fx+ i 1))))))
                        (set! mask-ok? #f)
                        (u64vector-set! amasks i am)))
                    (u64vector-set! amasks i computed))))
              (unless mask-ok? (set! valid? #f))
              (set! (emmu-kv-tree-state-eff-n st) n-nodes)
              (set! (emmu-kv-tree-state-is-chain? st) chain?)))
          (if (not valid?)
            #f
            (begin
              (set! (emmu-kv-tree-state-spine-len st) spine-pos)
              (set! (emmu-kv-tree-state-trees-staged st)
                    (fx+ (emmu-kv-tree-state-trees-staged st) 1))
              (set! (emmu-kv-tree-state-nodes-verified st)
                    (fx+ (emmu-kv-tree-state-nodes-verified st)
                         (emmu-kv-tree-state-eff-n st)))
              (emmu-kv-pack-plan-u8! st spine-pos 0)
              #t)))))))

;; Walk the exact greedy verified path from root `0` in pure Scheme.
;; Proves & enforces Lean Theorem 6 (`acc_nodes[i] >= i`), packs compaction plan
;; into `plan-u8`, writes accepted tokens into `out-accepted-s32`, and returns
;; an `emmu-kv-commit-result`.
(def (emmu-kv-commit-greedy-path! (st : emmu-kv-tree-state)
                                  pred-s32
                                  out-accepted-s32)
  => emmu-kv-commit-result
  (let* ((eff-n    (emmu-kv-tree-state-eff-n st))
         (eff-toks (emmu-kv-tree-state-eff-tokens st))
         (eff-pars (emmu-kv-tree-state-eff-parents st))
         (acc      (emmu-kv-tree-state-acc-nodes st))
         (pos0     (emmu-kv-tree-state-spine-len st)))
    (let lp ((cur 0) (n-acc 0) (non-contig? #f))
      (let* ((pred-tok (s32vector-ref pred-s32 cur))
             (next-acc (fx+ n-acc 1))
             (nc?      (or non-contig? (not (fx= cur n-acc)))))
        ;; Lean Theorem 6 runtime assertion: strictly monotonic in-place compaction!
        (when (fx< cur n-acc)
          (error "emmu-kv-commit-greedy-path!: monotonicity violation acc[i] < i" cur n-acc))
        (u32vector-set! acc n-acc cur)
        (s32vector-set! out-accepted-s32 n-acc pred-tok)
        ;; Find earliest child of `cur` whose speculated token equals `pred-tok`
        (let ((match-child
                (let scan ((j (fx+ cur 1)))
                  (cond ((fx>= j eff-n) -1)
                        ((and (fx= (s32vector-ref eff-pars j) cur)
                              (fx= (s32vector-ref eff-toks j) pred-tok))
                         j)
                        (else (scan (fx+ j 1)))))))
          (if (and (fx>= match-child 0) (fx< next-acc eff-n))
            (lp match-child next-acc nc?)
            (let ((new-spine (fx+ pos0 next-acc))
                  (need-c?   (and (not (emmu-kv-tree-state-is-chain? st)) nc?)))
              (set! (emmu-kv-tree-state-spine-len st) new-spine)
              (set! (emmu-kv-tree-state-nodes-accepted st)
                    (fx+ (emmu-kv-tree-state-nodes-accepted st) next-acc))
              (if need-c?
                (set! (emmu-kv-tree-state-compactions-run st)
                      (fx+ (emmu-kv-tree-state-compactions-run st) 1))
                (set! (emmu-kv-tree-state-compactions-skipped st)
                      (fx+ (emmu-kv-tree-state-compactions-skipped st) 1)))
              (emmu-kv-pack-plan-u8! st pos0 next-acc)
              (make-emmu-kv-commit-result next-acc need-c? new-spine))))))))

;; -------------------------------------------------------------------------
;; 3. Pure-Scheme Orchestration Over Stateless GPU Hardware Actuator Primitives
;; -------------------------------------------------------------------------

;; Verify a speculative tree (or chain) entirely from Scheme using stateless actuator closures:
;;   forward-plan-fn: (toks-s32 n run-lmhead akb plan-u8 out-preds meta4) -> rc
;;   compact-kv-fn:   (plan-u8) -> rc
;;   set-pos-fn:      (new-pos) -> void
;;   pos-fn:          () -> fixnum
;;   has-recur-fn:    () -> boolean
;;   recur-snap-fn:   () -> rc
;;   recur-restore-fn:() -> rc
;;   recur-replay-fn: (n-acc) -> rc
;;   step-fn:         (tok temp seed) -> (values next-tok nan-inf)
;; Returns `(values n-acc nan-inf)`.
(def (emmu-kv-verify-tree-on-actuator! (st : emmu-kv-tree-state)
                                       toks-s32 pars-s32 ascent-masks-opt n-nodes akb
                                       temp seed out-accepted-s32 meta4
                                       forward-plan-fn compact-kv-fn set-pos-fn pos-fn
                                       has-recur-fn recur-snap-fn recur-restore-fn
                                       recur-replay-fn step-fn
                                       (prefer-snap? #t))
  (if (or (fx<= n-nodes 1) (> temp 1e-4))
    (let-values (((nxt nanf) (step-fn (s32vector-ref toks-s32 0) temp seed)))
      (if (or (fx< nxt 0) (fx> nanf 0))
        (values 0 1)
        (begin
          (s32vector-set! out-accepted-s32 0 nxt)
          (values 1 0))))
    (let* ((saved-pos (pos-fn))
           (has-rec?  (has-recur-fn))
           (ok?       (emmu-kv-stage-tree! st saved-pos toks-s32 pars-s32 n-nodes
                                           ascent-masks-opt has-rec?)))
      (if (not ok?)
        (values 0 1)
        ;; ADR-0168: Profile-driven snap-vs-readonly recurrent policy (`prefer-snap?` comes
        ;; from `profile-prefer-snap-over-ro-gdn?` on the active hardware profile!).
        (let ((ro-gdn? (and (not prefer-snap?) has-rec? (fx<= (emmu-kv-tree-state-eff-n st) 8))))
          (when (and has-rec? (not ro-gdn?)) (recur-snap-fn))
          (let* ((eff-n (emmu-kv-tree-state-eff-n st))
                 (preds (emmu-kv-tree-state-pred-tokens st))
                 (rc    (forward-plan-fn (emmu-kv-tree-state-eff-tokens st)
                                         eff-n 1 akb
                                         (emmu-kv-tree-state-plan-u8 st)
                                         preds meta4))
                 (nanf  (u32vector-ref meta4 0)))
            (if (or (not (fx= rc 0)) (fx> nanf 0))
              (begin
                (set-pos-fn saved-pos)
                (when has-rec? (recur-restore-fn))
                (values 0 1))
              (let* ((res   (emmu-kv-commit-greedy-path! st preds out-accepted-s32))
                     (n-acc (emmu-kv-commit-result-n-acc res)))
                (when (emmu-kv-commit-result-needs-compact? res)
                  (compact-kv-fn (emmu-kv-tree-state-plan-u8 st)))
                (set-pos-fn (emmu-kv-commit-result-new-spine-len res))
                ;; ADR-0094 zero-rollback rank-k commit (`ro-gdn?` commits exact prefix 0..n_acc-1
                ;; onto untouched S_0 for ANY 1 <= n_acc <= eff-n; B>8 replays on partial accept).
                (when (and has-rec? (or ro-gdn? (fx< n-acc eff-n)))
                  (recur-restore-fn)
                  (set-pos-fn saved-pos)
                  (recur-replay-fn n-acc)
                  (set-pos-fn (emmu-kv-commit-result-new-spine-len res)))
                (values n-acc 0)))))))))

;; Pure-Scheme reduced-K self-draft loop over the stateless actuator (zero C control loop!).
(def (emmu-kv-self-draft-on-actuator! (st : emmu-kv-tree-state)
                                      (start-tok : :fixnum)
                                      (max-n : :fixnum)
                                      (draft-topk : :fixnum)
                                      (eos-id : :fixnum)
                                      forward-plan-fn set-pos-fn pos-fn max-seq-fn
                                      has-recur-fn recur-snap-fn recur-restore-fn)
  (let* ((want      (fxmin 16 (fxmax 0 max-n)))
         (saved-pos (pos-fn))
         (mseq      (max-seq-fn))
         (has-rec?  (has-recur-fn)))
    (if (or (fx<= want 0) (fx>= (fx+ saved-pos want 1) mseq))
      '()
      (let ((in1   (make-s32vector 1 0))
            (out1  (make-s32vector 1 0))
            (meta4 (make-u32vector 4 0))
            (ak    (if (fx> draft-topk 0) draft-topk 2)))
        (when has-rec? (recur-snap-fn))
        (let lp ((i 0) (cur start-tok) (acc '()))
          (if (fx>= i want)
            (begin
              (set-pos-fn saved-pos)
              (when has-rec? (recur-restore-fn))
              (reverse acc))
            (begin
              (s32vector-set! in1 0 cur)
              (let ((rc (forward-plan-fn in1 1 1 ak #f out1 meta4)))
                (if (or (not (fx= rc 0)) (fx> (u32vector-ref meta4 0) 0))
                  (begin
                    (set-pos-fn saved-pos)
                    (when has-rec? (recur-restore-fn))
                    (reverse acc))
                  (let ((nxt (s32vector-ref out1 0)))
                    (if (and (fx>= eos-id 0) (fx= nxt eos-id))
                      (begin
                        (set-pos-fn saved-pos)
                        (when has-rec? (recur-restore-fn))
                        (reverse (cons nxt acc)))
                      (lp (fx+ i 1) nxt (cons nxt acc)))))))))))))
