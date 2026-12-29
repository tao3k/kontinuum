;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: Runtime.Decode.Features.StructuralGrammar
;;; Module:    `thought-graph-decode-hook.ss` (RFC-0004 §3.6 Decode Engine Transducer)
;;;
;;; Pure Per-Step Non-Blocking Epistemic Decode Transducer for `Runtime.Decode` (`bts7a`):
;;;   - Strictly Inference-Engine Kernel Duty: ZERO embedded LLM loops, ZERO prompt
;;;     engineering, ZERO `server/` imports, ZERO C/FFI.
;;;   - Driven synchronously by the engine's decode loop (`begin-turn!` + `step!`):
;;;       1. Turn-Start Warm Capsule / `L0` Intercept (`0` `<think>` decode waves on
;;;          A/B `PackStore` cache hit with `m_t > 2 * eps_hw`, or `1` reanchor wave
;;;          in `[0, 2 * eps_hw]`, else `R1-Hard` 0-DRAM forced prefix tokens).
;;;       2. O(1) `defregion-plan` (`scan-thought-clause-regions-fast`) Clause-Boundary
;;;          Trap: skips CST/Datalog overhead on non-boundary tokens; triggers zero-CST
;;;          `fold-thought-source->holes` + Ternary `WY-Fold` + Double-Barrier
;;;          (`think-trap` Triple-Barrier + 60-bit Conformal `ASCENT`) ONLY on clause end.
;;;       3. Emits exact `mcone-super32-wave-schedule` (`Super32` 0-FN survivor blocks +
;;;          Huawei Ascend DaVinci `Asymmetric-Vector/UB` vs `PingPong-UB-Packed-Cube`
;;;          `152 KiB <= 256 KiB` dispatch plan) for the next `ContinuationBatch` wave.

(import :tao3k/kontinuum/std/algorithms/interval-pruner
        :tao3k/kontinuum/runtime/emmu-kv/short-circuit-mmu
        :tao3k/kontinuum/runtime/continuation/features/think-trap/types
        :tao3k/kontinuum/runtime/continuation/features/think-trap/governor
        :tao3k/kontinuum/reasoning/temporal-causality/think-risk-semiring
        :tao3k/kontinuum/reasoning/temporal-causality/think-deduction
        "types.ss"
        "registry.ss"
        "engine.ss"
        "thought-graph-ast.ss"
        "thought-graph-fold.ss"
        "thought-graph-ascent-coupling.ss"
        "thought-graph-wy-fold.ss"
        "thought-graph-ascend-super32.ss"
        "thought-graph-lemma-capsule.ss"
        "thought-graph-capsule-packstore.ss" :std/sync/atomic)

(export
  (struct-out epistemic-decode-transducer)
  (struct-out epistemic-decode-step-directive)
  create-epistemic-decode-transducer
  epistemic-decode-transducer-begin-turn!
  epistemic-decode-transducer-step! thought-graph-decode-hook-fault-count reset-thought-graph-decode-hook-fault-count!)
(def *thought-graph-decode-hook-fault-count* (make-atomic-fxbox 0)) (def (thought-graph-decode-hook-fault-count) => :fixnum (atomic-fxbox-ref *thought-graph-decode-hook-fault-count* (memory-order acquire))) (def (reset-thought-graph-decode-hook-fault-count!) => :void (atomic-fxbox-set! *thought-graph-decode-hook-fault-count* 0 (memory-order release)) (void)) (def (%thought-graph-decode-hook-record-fault! _e) (atomic-fxbox-fetch-add! *thought-graph-decode-hook-fault-count* 1 (memory-order relaxed)) (void))

;; ============================================================================
;; 1. Typed `final: #t` Decode Engine Transducer State & Step Directive
;; ============================================================================

(defstruct epistemic-decode-transducer
  ((spec                : ascent-think-spec)
   (goal-id             : :symbol)
   (initial-skeleton    : :string)
   (meta-holes          : :list)
   (lr-oracle-iface     : :t)
   (ternary-cut         : thought-ternary-cut-state)
   (trap-session        : think-trap-session)
   (super32-slab-opt    : :t)
   (n-prefix-blocks     : :fixnum)
   (head-dim            : :fixnum)
   (capsule-cache-opt   : :t)
   (emmu-opt            : :t)
   (emmu-slot           : :fixnum)
   (accumulated-source  : :string)
   (risk-profiles       : :list)
   (lineage-epoch       : :fixnum)
   (unified-floor-byte  : :fixnum)
   (last-clause-count   : :fixnum)
   (reclaimed-kv-total  : :fixnum)
   (closed?             : :boolean))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#epistemic-decode-transducer)

(defstruct epistemic-decode-step-directive
  ((action              : :symbol)
   (reason              : :symbol)
   (forced-r1-tokens    : :s32vector)
   (inject-text         : :string)
   (active-source       : :string)
   (next-wave-width-bq  : :fixnum)
   (lineage-epoch       : :fixnum)
   (reclaimed-kv-tokens : :fixnum)
   (re-reasoning-waves  : :fixnum)
   (l0-graduated?       : :boolean)
   (wave-schedule-opt   : :t)
   (exported-capsule-opt : :t))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#epistemic-decode-step-directive)

(def (%make-wave-queries (bq : :fixnum) (head-dim : :fixnum)) => :list
  (let ((s (fl/ 1.0 (flsqrt (exact->inexact (fxmax 8 head-dim))))))
    (:- (let lp ((k 0) (acc '()))
          (if (fx>= k (fxmax 1 bq))
            (reverse acc)
            (let ((q (make-f32vector head-dim s)))
              (f32vector-set! q (fxmodulo k head-dim) (fl* s 1.04))
              (lp (fx+ k 1) (cons q acc)))))
        :list)))

(def (%compute-transducer-wave-sched (tr : epistemic-decode-transducer)
                                     (bq : :fixnum)
                                     (stage-idx : :fixnum))
  (using (t tr :- epistemic-decode-transducer)
    (if (not (interval-pruner-slab? t.super32-slab-opt))
      #f
      (schedule-mcone-wave-super32-ascend
        (:- t.super32-slab-opt interval-pruner-slab)
        (%make-wave-queries bq t.head-dim)
        t.n-prefix-blocks
        stage-idx: stage-idx
        n-q-heads: 64
        n-kv-heads: 4
        head-dim: t.head-dim
        post-softcap-mu2: (thought-ternary-cut-state-emuu-logmass-mu2 t.ternary-cut)))))

(def (create-epistemic-decode-transducer
       (spec               : ascent-think-spec)
       (goal-id            : :symbol)
       (initial-skeleton   : :string)
       meta-holes:         (meta-holes         : :list   := '())
       bpe-codec-opt:      (bpe-codec-opt      #f)
       ternary-cut-opt:    (ternary-cut-opt    #f)
       min-think-budget:   (min-think-budget   : :fixnum := 32)
       min-stable-k:       (min-stable-k       : :fixnum := 3)
       super32-slab-opt:   (super32-slab-opt   #f)
       n-prefix-blocks:    (n-prefix-blocks    : :fixnum := 128)
       head-dim:           (head-dim           : :fixnum := 128)
       capsule-cache-opt:  (capsule-cache-opt  #f)
       emmu-opt:           (emmu-opt           #f)
       emmu-slot:          (emmu-slot          : :fixnum := 0)
       lineage-epoch:      (lineage-epoch      : :fixnum := 1)
       unified-floor-byte: (unified-floor-byte : :fixnum := 0)
       reg:                (reg : grammar-catalog-registry := default-grammar-catalog-registry))
  => epistemic-decode-transducer
  (let* ((snap   (pin-turn-grammar-snapshot 'thought-graph-ast 1 reg))
         (lr-oif (and (grammar-turn-snapshot? snap)
                      (BpeCodecIface? bpe-codec-opt)
                      (let-values (((oif _raw) (make-lr-structural-oracle-iface snap bpe-codec-opt)))
                        oif)))
         (cut0   (if (thought-ternary-cut-state? ternary-cut-opt)
                   (snapshot-thought-ternary-cut (:- ternary-cut-opt thought-ternary-cut-state))
                   (make-thought-ternary-cut-root 16 4 unified-floor-byte lineage-epoch 0)))
         (pol    (make-certified-shortcircuit-think-policy (fxmax 32 min-think-budget) (fxmax 3 min-stable-k)))
         (tsess  (make-initial-think-trap-session pol)))
    (make-epistemic-decode-transducer
      spec goal-id initial-skeleton meta-holes lr-oif cut0 tsess
      super32-slab-opt n-prefix-blocks head-dim capsule-cache-opt
      emmu-opt emmu-slot "" '() lineage-epoch unified-floor-byte 0 0 #f)))

;; ============================================================================
;; 2. Turn-Start Warm Capsule Intercept vs `R1-Hard` 0-DRAM Forced Prefix
;; ============================================================================

(def (epistemic-decode-transducer-begin-turn!
       (tr              : epistemic-decode-transducer)
       tau-cert-milli:  (tau-cert-milli : :integer := +ascent-tau-cert-default-milli+)
       eps-hw-milli:    (eps-hw-milli   : :fixnum  := +tier-c-cross-silicon-eps-milli+))
  => epistemic-decode-step-directive
  (using (t tr :- epistemic-decode-transducer)
    (let ((hit (and (thought-capsule-cache? t.capsule-cache-opt)
                    (thought-capsule-cache-lookup
                      (:- t.capsule-cache-opt thought-capsule-cache)
                      t.spec t.goal-id t.lineage-epoch))))
      (if (thought-certified-lemma-capsule? hit)
        (let ((mnt (mount-certified-lemma-capsule-into-target!
                     (:- hit thought-certified-lemma-capsule)
                     t.initial-skeleton t.spec t.ternary-cut
                     target-meta-holes: t.meta-holes
                     target-lineage-epoch: t.lineage-epoch
                     tau-cert-milli: tau-cert-milli
                     eps-hw-milli: eps-hw-milli
                     emmu-opt: t.emmu-opt
                     emmu-slot: t.emmu-slot)))
          (using (m mnt :- thought-capsule-mount-outcome)
            (if m.mounted?
              (begin
                (set! t.ternary-cut m.mounted-cut)
                (set! t.accumulated-source m.mounted-source)
                (set! t.reclaimed-kv-total m.drafter-dirty-tokens-avoided)
                (set! t.closed? (fx= m.target-re-reasoning-waves 0))
                (make-epistemic-decode-step-directive
                  (if (fx= m.target-re-reasoning-waves 0)
                    'warm-capsule-bypass-think
                    'warm-capsule-tie-reanchor-1wave)
                  m.reason
                  '#s32()
                  (if (fx= m.target-re-reasoning-waves 0) "</think>\n\n" "")
                  m.mounted-source
                  1 t.lineage-epoch m.drafter-dirty-tokens-avoided
                  m.target-re-reasoning-waves m.l0-graduated?
                  (%compute-transducer-wave-sched tr 1 0)
                  hit))
              (%emit-cold-r1-prefix-directive tr))))
        (%emit-cold-r1-prefix-directive tr)))))

(def (%emit-cold-r1-prefix-directive (tr : epistemic-decode-transducer))
  => epistemic-decode-step-directive
  (using (t tr :- epistemic-decode-transducer)
    (let* ((forced-s32
             (if (not (StructuralGrammarOracleIface? t.lr-oracle-iface))
               '#s32()
               (let* ((buf (make-s32vector 32 0))
                      (n   (StructuralGrammarOracleIface-probe-forced-span!
                             t.lr-oracle-iface -1 buf 32))
                      (out (make-s32vector (fxmax 0 n) 0)))
                 (do ((i 0 (fx+ i 1))) ((fx>= i n))
                   (s32vector-set! out i (s32vector-ref buf i)))
                 out)))
           (sched (%compute-transducer-wave-sched tr 1 0)))
      (make-epistemic-decode-step-directive
        (if (fx> (s32vector-length forced-s32) 0)
          'emit-r1-forced-prefix
          'begin-cold-think-wave)
        'cold-turn-initialized
        forced-s32 "" t.accumulated-source 1 t.lineage-epoch
        t.reclaimed-kv-total 0 #f sched #f))))

;; ============================================================================
;; 3. Per-Chunk / Per-Clause Streaming Epistemic Decode Step Transducer
;; ============================================================================

(def (epistemic-decode-transducer-step!
       (tr                     : epistemic-decode-transducer)
       (emitted-chunk          : :string)
       answer-vote:            (answer-vote            'goal-pending)
       dirty-step-tokens:      (dirty-step-tokens      : :fixnum  := 0)
       lemma-token-vecs:       (lemma-token-vecs       : :list    := '())
       hole-risk-profile-opt:  (hole-risk-profile-opt  #f)
       min-logit-margin-milli: (min-logit-margin-milli : :fixnum  := 52)
       tau-cert-milli:         (tau-cert-milli         : :integer := +ascent-tau-cert-default-milli+))
  => epistemic-decode-step-directive
  (using (t tr :- epistemic-decode-transducer)
    (if t.closed?
      (make-epistemic-decode-step-directive
        'already-closed-think 'think-phase-already-terminated '#s32() ""
        t.accumulated-source 0 t.lineage-epoch t.reclaimed-kv-total 0 #t #f #f)
      (let* ((next-src (string-append t.accumulated-source emitted-chunk))
             (_        (set! t.accumulated-source next-src))
             (_        (when (thought-hole-risk-profile? hole-risk-profile-opt)
                         (set! t.risk-profiles (cons hole-risk-profile-opt t.risk-profiles))))
             (has-end? (let ((sl (string-length next-src)))
                         (and (fx> sl 0)
                              (let lp ((k (fx- sl 1)))
                                (cond
                                  ((fx< k 0) #f)
                                  ((char-whitespace? (string-ref next-src k)) (lp (fx- k 1)))
                                  (else (char=? (string-ref next-src k) #\})))))))
             (regions  (scan-thought-clause-regions-fast
                         (if has-end? next-src (string-append next-src "}"))))
             (n-cl     (length regions)))
        ;; Fast O(1) non-boundary pass-through: zero CST/Datalog invocation mid-token!
        (if (and (fx<= n-cl t.last-clause-count) (not has-end?))
          (begin
            (think-trap-session-record-step! t.trap-session answer-vote)
            (make-epistemic-decode-step-directive
              'continue-decode 'mid-clause-streaming '#s32() ""
              next-src 1 t.lineage-epoch t.reclaimed-kv-total 0 #f #f #f))
          (begin
            (set! t.last-clause-count n-cl)
            ;; Condense solved subgoal scratch tokens via complete Ternary `WY-Fold` (`0` Conv1D leak!)
            (when (and (fx> dirty-step-tokens (length lemma-token-vecs))
                       (pair? lemma-token-vecs))
              (let* ((rm (if (thought-hole-risk-profile? hole-risk-profile-opt)
                           (using (p (:- hole-risk-profile-opt thought-hole-risk-profile)
                                     :- thought-hole-risk-profile)
                             (ascent-conformal-lcb-risk-milli p.p-hat p.eps-ece p.mahal-x100))
                           15))
                     (wf (condense-certified-subgoal-wy-fold!
                           t.ternary-cut dirty-step-tokens lemma-token-vecs rm
                           unified-floor-byte: t.unified-floor-byte
                           tau-cert-milli: tau-cert-milli)))
                (when (thought-wy-fold-outcome-admitted? wf)
                  (set! t.ternary-cut (thought-wy-fold-outcome-folded-cut wf))
                  (set! t.reclaimed-kv-total
                        (fx+ t.reclaimed-kv-total
                             (thought-wy-fold-outcome-reclaimed-kv-slots wf))))))
            ;; If full `thought { ... }` frame is not closed yet, keep streaming clauses!
            (if (not has-end?)
              (begin
                (think-trap-session-record-step! t.trap-session answer-vote)
                (make-epistemic-decode-step-directive
                  'continue-decode 'clause-boundary-recorded '#s32() ""
                  next-src 1 t.lineage-epoch t.reclaimed-kv-total 0 #f
                  (%compute-transducer-wave-sched tr 1 n-cl) #f))
              ;; Complete `ThoughtGraphAST` frame ready -> run zero-CST fold + Double-Barrier Governor!
              (let-values (((parse-ok? holes)
                            (with-catch
                              (lambda (_e) (%thought-graph-decode-hook-record-fault! _e) (values #f '()))
                              (lambda ()
                                (let-values (((hs _gid _gdeps _b)
                                              (fold-thought-source->holes next-src t.meta-holes)))
                                  (values #t hs))))))
                (if (not parse-ok?)
                  (make-epistemic-decode-step-directive
                    'malformed-thought-ast-fail-closed 'syntax-rejected '#s32() ""
                    next-src 0 t.lineage-epoch t.reclaimed-kv-total 0 #f #f #f)
                  (begin
                  ;; Account for decoded subgoal tokens in `think-trap-session` token budget
                  (when (fx> dirty-step-tokens 1)
                    (do ((k 0 (fx+ k 1))) ((fx>= k (fxmin 64 (fx- dirty-step-tokens 1))))
                      (think-trap-session-record-step! t.trap-session answer-vote)))
                  (let* ((waves (partition-thought-ast-mcone-waves holes))
                         (bq    (if (pair? waves) (length (car waves)) 1))
                         (sched (%compute-transducer-wave-sched tr bq n-cl))
                         (gov   (govern-thought-graph-trap-step!
                                  t.trap-session next-src t.spec answer-vote
                                  meta-holes: t.meta-holes
                                  risk-profiles: t.risk-profiles
                                  lineage-epoch: t.lineage-epoch
                                  unified-floor-byte: t.unified-floor-byte
                                  tau-cert-milli: tau-cert-milli))
                         (gact  (thought-trap-governed-outcome-action gov))
                         (cegar (thought-trap-governed-outcome-cegar-outcome gov)))
                    (cond
                      ((eq? gact 'force-close-think-r1-hard)
                       (set! t.closed? #t)
                       (let* ((l0-out (and t.emmu-opt
                                           (promote-certified-thought-to-emmu-l0!
                                             t.emmu-opt t.emmu-slot
                                             (make-eva (fx+ 3072 t.lineage-epoch)
                                                       9 3 #b1111 (u64vector 1 2 3 4) 2 #f)
                                             (lambda (ctx) (cons 'transducer-l0 ctx))
                                             (thought-ascent-cegar-outcome-conformal-report cegar)
                                             t.lineage-epoch t.lineage-epoch
                                             tau-cert-milli: tau-cert-milli)))
                              (l0-ok? (and l0-out
                                           (thought-l0-graduation-outcome-graduated-l0? l0-out) #t)))
                         (let-values (((cap-ok? _crsn cap-opt)
                                       (export-certified-thought-lemma-capsule
                                         next-src t.spec
                                         meta-holes: t.meta-holes
                                         risk-profiles: t.risk-profiles
                                         lineage-epoch: t.lineage-epoch
                                         min-logit-margin-milli: min-logit-margin-milli
                                         post-softcap-mu2:
                                           (thought-ternary-cut-state-emuu-logmass-mu2 t.ternary-cut)
                                         reclaimed-dirty-tokens: t.reclaimed-kv-total
                                         tau-cert-milli: tau-cert-milli)))
                           (when (and cap-ok?
                                      (thought-certified-lemma-capsule? cap-opt)
                                      (thought-capsule-cache? t.capsule-cache-opt))
                             (thought-capsule-cache-put!
                               (:- t.capsule-cache-opt thought-capsule-cache)
                               (:- cap-opt thought-certified-lemma-capsule)
                               t.spec
                               tau-cert-milli: tau-cert-milli))
                           (make-epistemic-decode-step-directive
                             'force-close-think-r1-hard
                             (thought-trap-governed-outcome-reason gov)
                             '#s32() "</think>\n\n" next-src 0 t.lineage-epoch
                             t.reclaimed-kv-total 0 l0-ok? sched
                             (and cap-ok? cap-opt)))))
                      ((eq? gact 'cegar-culprit-repaired)
                       (let ((rep-src (thought-ascent-cegar-outcome-repaired-source cegar))
                             (new-ep  (thought-ascent-cegar-outcome-new-lineage-epoch cegar)))
                         (set! t.accumulated-source rep-src)
                         (set! t.lineage-epoch new-ep)
                         (make-epistemic-decode-step-directive
                           'rewind-culprit-cone-r0
                           'culprit-cone-invalidated
                           '#s32() "" rep-src bq new-ep
                           t.reclaimed-kv-total 1 #f sched #f)))
                      (else
                       (make-epistemic-decode-step-directive
                         'advance-mcone-wave gact '#s32() "" next-src
                         bq t.lineage-epoch t.reclaimed-kv-total 0 #f sched #f))))))))))))))
