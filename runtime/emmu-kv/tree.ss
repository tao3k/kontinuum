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

(import (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops u8-put-u32-le! u8-put-u64-le!)
        :tao3k/kontinuum/runtime/emmu-kv/types)

(export
  make-emmu-kv-tree
  emmu-kv-tree-reset!
  emmu-kv-tree-set-causal-experts!
  emmu-kv-pack-plan-u8!
  emmu-kv-stage-tree!
  emmu-kv-commit-greedy-path!
  emmu-kv-verify-tree-on-actuator!)

;; -------------------------------------------------------------------------
;; 1. Zero-Allocation Little-Endian POD Packers (Lean Theorem 16: 1120 bytes)
;; -------------------------------------------------------------------------

(def (%u8-put-u32-le! (u : :u8vector) (off : :fixnum) (v : :integer)) (u8-put-u32-le! u off v))
(def (%u8-put-u64-le! (u : :u8vector) (off : :fixnum) (v : :integer)) (u8-put-u64-le! u off v))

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
                          (recurrent-only? #f)
                          (max-branch-nodes #f))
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
        (let ((stage-n (if (and (not recurrent-only?) (not chain?)
                                (fixnum? max-branch-nodes) (fx> n-nodes max-branch-nodes))
                         max-branch-nodes
                         n-nodes)))
          ;; 2. Project deepest root-to-leaf chain ONLY when `recurrent-only?` (PLE or EmmuKvLinearChain.)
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
            ;; Pure KV tree OR Zero-Blit Tree-WY GDN (`stage-n <= 8`): adopt & cross-check ASCENT masks!
            (let ((mask-ok? #t))
              (do ((i 0 (fx+ i 1))) ((fx= i stage-n))
                (let* ((p (s32vector-ref parents-s32 i))
                       (self-bit (arithmetic-shift 1 i))
                       (computed (if (fx= i 0) 1 (bitwise-ior (u64vector-ref amasks p) self-bit))))
                  (s32vector-set! eff-toks i (s32vector-ref tokens-s32 i))
                  (s32vector-set! eff-pars i p)
                  (if (and ascent-masks-opt (fx< i (u64vector-length ascent-masks-opt)))
                    (let ((am (u64vector-ref ascent-masks-opt i)))
                      (if (or (zero? (bitwise-and am 1))
                              (zero? (bitwise-and am self-bit))
                              (not (zero? (arithmetic-shift am (fx- (fx+ i 1))))))
                        (set! mask-ok? #f)
                        (u64vector-set! amasks i am)))
                    (u64vector-set! amasks i computed))))
              (unless mask-ok? (set! valid? #f))
              (set! (emmu-kv-tree-state-eff-n st) stage-n)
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
;; Supports optional `forced-prefix-len` (`R1` hard-certified zero-DRAM prefix
;; `slots [1 .. forced-prefix-len]` unconditionally committed before greedy
;; speculative tree verification begins at `cur = forced-prefix-len`).
;; Proves & enforces Lean Theorem 6 (`acc_nodes[i] >= i`), packs compaction plan
;; into `plan-u8`, writes accepted tokens into `out-accepted-s32`, and returns
;; an `emmu-kv-commit-result`.
(def (emmu-kv-commit-greedy-path! (st : emmu-kv-tree-state)
                                  pred-s32
                                  out-accepted-s32
                                  (commit-limit-opt #f)
                                  (forced-prefix-len : :fixnum := 0)
                                  (quotient-match-fn #f))
  => emmu-kv-commit-result
  (let* ((eff-n    (emmu-kv-tree-state-eff-n st))
         (c-lim    (if (and (fixnum? commit-limit-opt) (fx> commit-limit-opt 0))
                     (fxmin eff-n commit-limit-opt)
                     eff-n))
         (eff-toks (emmu-kv-tree-state-eff-tokens st))
         (eff-pars (emmu-kv-tree-state-eff-parents st))
         (acc      (emmu-kv-tree-state-acc-nodes st))
         (pos0     (emmu-kv-tree-state-spine-len st))
         ;; Validate forced prefix chain (`parent[i] == i - 1` for `i = 1 .. fpl`).
         (fpl      (let chk ((i 1 :- :fixnum) (lim (fxmax 0 (fxmin forced-prefix-len (fx- c-lim 1)))))
                     (if (fx> i lim)
                       lim
                       (if (fx= (s32vector-ref eff-pars i) (fx- i 1))
                         (chk (fx+ i 1) lim)
                         (fx- i 1))))))
    ;; Unconditionally commit `R1` forced prefix tokens `eff-toks[1 .. fpl]` (`acc[i] = i`).
    (do ((i 0 (fx+ i 1))) ((fx>= i fpl))
      (u32vector-set! acc i i)
      (s32vector-set! out-accepted-s32 i (s32vector-ref eff-toks (fx+ i 1))))
    (let lp ((cur fpl) (n-acc fpl) (non-contig? #f))
      (let* ((pred-tok (s32vector-ref pred-s32 cur))
             (next-acc (fx+ n-acc 1))
             (nc?      (or non-contig? (not (fx= cur n-acc)))))
        ;; Lean Theorem 6 runtime assertion: strictly monotonic in-place compaction!
        (when (fx< cur n-acc)
          (error "emmu-kv-commit-greedy-path!: monotonicity violation acc[i] < i" cur n-acc))
        (u32vector-set! acc n-acc cur)
        ;; Find earliest committable child (`< c-lim`) of `cur`:
        ;;   1. Always prefer strict bit-exact match `eff-toks[j] == pred-tok`.
        ;;   2. Under opt-in RFC-0005 Dim I-B (`quotient-match-fn`), fall back to an
        ;;      idempotent canonical quotient match and emit `eff-toks[j]` so GPU KV/GDN
        ;;      slot and transcript token stay 100% identical (zero schizophrenia!).
        (let* ((strict-child
                 (let scan ((j (fx+ cur 1)))
                   (cond ((fx>= j c-lim) -1)
                         ((and (fx= (s32vector-ref eff-pars j) cur)
                               (fx= (s32vector-ref eff-toks j) pred-tok))
                          j)
                         (else (scan (fx+ j 1))))))
               (match-child
                 (if (or (fx>= strict-child 0) (not quotient-match-fn))
                   strict-child
                   (let qscan ((j (fx+ cur 1)))
                     (cond ((fx>= j c-lim) -1)
                           ((and (fx= (s32vector-ref eff-pars j) cur)
                                 (quotient-match-fn (s32vector-ref eff-toks j) pred-tok))
                            j)
                           (else (qscan (fx+ j 1)))))))
               (emit-tok (if (and (fx>= match-child 0) (fx< strict-child 0))
                           (s32vector-ref eff-toks match-child)
                           pred-tok)))
          (s32vector-set! out-accepted-s32 n-acc emit-tok)
          (if (and (fx>= match-child 0) (fx< next-acc c-lim))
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
                                       (prefer-snap? #t)
                                       (force-linear? #f)
                                       (recur-restore-replay-fn #f)
                                       (has-ple? #f)
                                       (inline-snap? #f)
                                       (commit-1cb-fn #f)
                                       (advance-ple-fn #f))
  (if (or (fx<= n-nodes 1) (> temp 1e-4))
    (let-values (((nxt nanf) (step-fn (s32vector-ref toks-s32 0) temp seed)))
      (if (or (fx< nxt 0) (fx> nanf 0))
        (values 0 1)
        (begin
          (s32vector-set! out-accepted-s32 0 nxt)
          (values 1 0))))
    (let* ((saved-pos (pos-fn))
           (has-rec?  (has-recur-fn))
           (proj-lin? (or force-linear? (and has-rec? has-ple?)))
           (max-br    (if (and has-rec? (not proj-lin?)) 8 #f))
           (ok?       (emmu-kv-stage-tree! st saved-pos toks-s32 pars-s32 n-nodes
                                           ascent-masks-opt proj-lin? max-br)))
      (if (not ok?)
        (values 0 1)
        ;; Zero-Blit Read-Only GDN (`ro-gdn?`): skips ALL `S_all` & `conv_state` snapshot/restore blits
        ;; on BOTH branching trees (`is_tree=1, B<=8`) AND non-PLE linear chains (`B<=8`), committing
        ;; ONLY the winning path `acc_nodes[0..n_acc-1]` directly onto untouched `conv_state` + `S_all`!
        (let* ((eff-n    (emmu-kv-tree-state-eff-n st))
               (branch?  (not (emmu-kv-tree-state-is-chain? st)))
               (ro-gdn?  (and has-rec? (fx<= eff-n 8) (or branch? (not has-ple?) (not prefer-snap?)))))
          (when (and has-rec? (not ro-gdn?) (not inline-snap?)) (recur-snap-fn))
          (let* ((preds (emmu-kv-tree-state-pred-tokens st))
                 (rc    (forward-plan-fn (emmu-kv-tree-state-eff-tokens st)
                                         eff-n 1 akb
                                         (emmu-kv-tree-state-plan-u8 st)
                                         preds meta4))
                 (nanf  (u32vector-ref meta4 0)))
            (if (or (not (fx= rc 0)) (fx> nanf 0))
              (begin
                (set-pos-fn saved-pos)
                (when (and has-rec? (or (not ro-gdn?) has-ple?)) (recur-restore-fn))
                (values 0 1))
              (let* ((res       (emmu-kv-commit-greedy-path! st preds out-accepted-s32))
                     (n-acc     (emmu-kv-commit-result-n-acc res))
                     (ncmp?     (emmu-kv-commit-result-needs-compact? res))
                     (new-spine (emmu-kv-commit-result-new-spine-len res))
                     (need-rep? (and has-rec? (or ro-gdn? (fx< n-acc eff-n)))))
                ;; Fused 1-CB commit (`3 CB -> 1 CB`, `0-ULP`): collapses KV compaction +
                ;; recurrent restore blits + stage-batched concurrent GDN replay into ONE CB!
                (cond
                  ((and (procedure? commit-1cb-fn) (or ncmp? need-rep?))
                   (set-pos-fn saved-pos)
                   (commit-1cb-fn
                     n-acc
                     (and need-rep? (or (not ro-gdn?) has-ple?))
                     (emmu-kv-tree-state-plan-u8 st)
                     ncmp?
                     need-rep?)
                   (set-pos-fn new-spine))
                  ((and (not ncmp?) (not need-rep?))
                   (when (procedure? advance-ple-fn) (advance-ple-fn))
                   (set-pos-fn new-spine))
                  (else
                   (when ncmp?
                     (compact-kv-fn (emmu-kv-tree-state-plan-u8 st)))
                   (set-pos-fn new-spine)
                   (when need-rep?
                     (if (and (not ro-gdn?) (not ncmp?) (procedure? recur-restore-replay-fn))
                       (begin
                         (set-pos-fn saved-pos)
                         (recur-restore-replay-fn n-acc)
                         (set-pos-fn new-spine))
                       (begin
                         (when (or (not ro-gdn?) has-ple?) (recur-restore-fn))
                         (set-pos-fn saved-pos)
                         (if ncmp?
                           (recur-replay-fn n-acc (emmu-kv-tree-state-plan-u8 st) #t)
                           (recur-replay-fn n-acc))
                         (set-pos-fn new-spine))))))
                (values n-acc 0)))))))))
