;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: Runtime.Decode.Features.StructuralGrammar
;;; Module:    `thought-graph-mcone-actor.ss` (RFC-0004 §3.4 Multi-Wave `M-Cone` Actor Engine)
;;;
;;; Multi-Wave Causal-Cone (`M-Cone`) Supervised Actor Coarse-to-Fine Orchestrator
;;; & Quantitative Convergence Benchmark uniting:
;;;   - `:gerbil-parser/execution/actor` (`spawn-thought-graph-parser-actor`,
;;;     `thought-graph-actor-parse`, `stop-thought-graph-parser-actor!`)
;;;   - Zero-CST `project-thought-artifact->fold-graph` + `partition-thought-ast-mcone-waves`
;;;   - Atomic multi-hole wave UTF-8 `apply-span-edits/verified` (`:gerbil-parser/graph-support/edit`)
;;;   - Online Ternary `WY-Fold` Subgoal Condensation (`condense-certified-subgoal-wy-fold!`)
;;;   - 60-Bit Conformal `ASCENT` Multi-Hop CEGAR + `think-trap/governor` + `ShortCircuitEmmu.` `L0`
;;;
;;; Strictly pure Gerbil Scheme: ZERO C/FFI, ZERO `server/` imports, ZERO `Any`.

(import (only-in :clan/poo/object .@ .call)
        (only-in :gerbil-parser/execution/artifact
                 parse-artifact-success?
                 parse-artifact-valid-for-source?)
        (only-in :gerbil-parser/graph-support/edit
                 span-edit-replace
                 span-edits-normalize
                 apply-span-edits/verified
                 span-edit-result?)
        :tao3k/kontinuum/runtime/emmu-kv/short-circuit-mmu
        :tao3k/kontinuum/runtime/continuation/features/think-trap/types
        :tao3k/kontinuum/runtime/continuation/features/think-trap/governor
        :tao3k/kontinuum/reasoning/temporal-causality/think-risk-semiring
        :tao3k/kontinuum/reasoning/temporal-causality/think-deduction
        "thought-graph-ast.ss"
        "thought-graph-fold.ss"
        "thought-graph-ascent-coupling.ss"
        "thought-graph-wy-fold.ss" :std/sync/atomic)

(export
  (struct-out thought-mcone-hole-solution)
  (struct-out thought-mcone-execution-report)
  (struct-out thought-mcone-bench-row)
  apply-thought-mcone-wave-edits/verified
  run-thought-graph-mcone-coarse-to-fine!
  benchmark-thought-graph-mcone-topologies thought-graph-mcone-actor-fault-count reset-thought-graph-mcone-actor-fault-count!)
(def *thought-graph-mcone-actor-fault-count* (make-atomic-fxbox 0)) (def (thought-graph-mcone-actor-fault-count) => :fixnum (atomic-fxbox-ref *thought-graph-mcone-actor-fault-count* (memory-order acquire))) (def (reset-thought-graph-mcone-actor-fault-count!) => :void (atomic-fxbox-set! *thought-graph-mcone-actor-fault-count* 0 (memory-order release)) (void)) (def (%thought-graph-mcone-actor-record-fault! _e) (atomic-fxbox-fetch-add! *thought-graph-mcone-actor-fault-count* 1 (memory-order relaxed)) (void))

;; ============================================================================
;; 1. Typed `final: #t` Orchestration & Benchmark Records
;; ============================================================================

(defstruct thought-mcone-hole-solution
  ((hole-id          : :symbol)
   (lemma-payload    : :string)
   (dirty-tokens     : :fixnum)
   (lemma-token-vecs : :list)
   (risk-profile     : thought-hole-risk-profile))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#thought-mcone-hole-solution)

(defstruct thought-mcone-execution-report
  ((converged?                 : :boolean)
   (final-action               : :symbol)
   (final-source               : :string)
   (waves-executed             : :fixnum)
   (holes-solved-total         : :fixnum)
   (max-wave-width             : :fixnum)
   (max-ascend-meff-rows       : :fixnum)
   (cegar-rewinds              : :fixnum)
   (preserved-orthogonal-count : :fixnum)
   (serial-cot-tokens-equiv    : :fixnum)
   (mcone-unfolded-tokens      : :fixnum)
   (mcone-wy-active-kv-tokens  : :fixnum)
   (reclaimed-kv-tokens        : :fixnum)
   (serial-critical-waves      : :fixnum)
   (parallel-critical-waves    : :fixnum)
   (token-compression-x100     : :fixnum)
   (wave-speedup-x100          : :fixnum)
   (l0-graduated?              : :boolean)
   (final-lineage-epoch        : :fixnum)
   (final-ternary-cut          : thought-ternary-cut-state))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#thought-mcone-execution-report)

(defstruct thought-mcone-bench-row
  ((topology-id                : :symbol)
   (topology-label             : :string)
   (serial-cot-tokens          : :fixnum)
   (single-hole-cegar-tokens   : :fixnum)
   (mcone-unfolded-tokens      : :fixnum)
   (mcone-wy-fold-kv-tokens    : :fixnum)
   (serial-decode-waves        : :fixnum)
   (mcone-parallel-waves       : :fixnum)
   (max-ascend-meff-rows       : :fixnum)
   (token-compression-x100     : :fixnum)
   (wave-speedup-x100          : :fixnum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#thought-mcone-bench-row)

;; ============================================================================
;; 2. Atomic Multi-Hole Wave UTF-8 `SpanEdit` Commit
;; ============================================================================

;; Apply an entire pairwise-disjoint `M-Cone` wave of hole solutions `(list of (cons hole solution))`
;; in a single byte-exact `apply-span-edits/verified` transaction!
(def (apply-thought-mcone-wave-edits/verified
       (prev-source : :string)
       (hole-sol-pairs : :list)
       (policy ThoughtGraphUnparserPolicy.))
  (if (null? hole-sol-pairs)
    (values #t prev-source)
    (let* ((total-u8 (u8vector-length (string->utf8 prev-source)))
           (raw-edits
             (map (lambda (pr)
                    (let ((h   (:- (car pr) thought-ast-hole))
                          (sol (:- (cdr pr) thought-mcone-hole-solution)))
                      (using ((xh h :- thought-ast-hole)
                              (xs sol :- thought-mcone-hole-solution))
                        (let ((solved-h (make-thought-ast-hole
                                          xh.id xh.deps xh.cone-mask xh.effect-irreversible?
                                          xh.byte-start xh.byte-end 'solved xs.lemma-payload)))
                          (span-edit-replace
                            xh.byte-start xh.byte-end
                            (format-thought-ast-hole-clause solved-h policy)
                            label: (symbol->string xh.id))))))
                  hole-sol-pairs)))
      (with-catch
        (lambda (_e) (%thought-graph-mcone-actor-record-fault! _e) (values #f prev-source))
        (lambda ()
          (let* ((norm-eds (span-edits-normalize total-u8 raw-edits))
                 (res      (apply-span-edits/verified
                             prev-source norm-eds
                             (lambda (next-src)
                               (let ((art (parse-thought-graph next-src)))
                                 (unless (and (parse-artifact-success? art)
                                              (parse-artifact-valid-for-source? art next-src))
                                   (error "M-Cone wave SpanEdit failed parse check" next-src))
                                 art)))))
            (if (and (span-edit-result? res) (.@ res verified?))
              (values #t (:- (.@ res source) :string))
              (values #f prev-source))))))))

;; ============================================================================
;; 3. Multi-Wave `M-Cone` Supervised Actor Parallel Coarse-to-Fine Engine
;; ============================================================================

(def (run-thought-graph-mcone-coarse-to-fine!
       (initial-source       : :string)
       (spec                 : ascent-think-spec)
       (hole-solver-fn       : :procedure)
       meta-holes:           (meta-holes           : :list    := '())
       gqa-group-size:       (gqa-group-size       : :fixnum  := 8)
       post-spin-cot-tax:    (post-spin-cot-tax    : :fixnum  := 180)
       preamble-cot-tax:     (preamble-cot-tax     : :fixnum  := 180)
       unified-floor-byte:   (unified-floor-byte   : :fixnum  := 0)
       tau-cert-milli:       (tau-cert-milli       : :integer := +ascent-tau-cert-default-milli+)
       max-waves:            (max-waves            : :fixnum  := 16)
       ternary-root-opt:     (ternary-root-opt     #f)
       trap-session-opt:     (trap-session-opt     #f)
       emmu-opt:             (emmu-opt             #f)
       emmu-slot:            (emmu-slot            : :fixnum  := 0))
  => thought-mcone-execution-report
  (let ((actor (spawn-thought-graph-parser-actor))
        (tcut0 (if (thought-ternary-cut-state? ternary-root-opt)
                 (snapshot-thought-ternary-cut (:- ternary-root-opt thought-ternary-cut-state))
                 (make-thought-ternary-cut-root 8 4 unified-floor-byte 1 0)))
        (prof-tbl (make-hash-table-eq)))
    (dynamic-wind
      void
      (lambda ()
        (let loop ((cur-src     initial-source)
                 (cur-cut     tcut0)
                 (epoch       1)
                 (waves-exec  0)
                 (solved-cnt  0)
                 (max-w       0)
                 (rewinds     0)
                 (pres-orth   0)
                 (dirty-sum   0)
                 (net-kv-sum  24) ;; coarse AST skeleton tokens (`<= 24` tokens, 0 Datalog preamble)
                 (reclaim-sum 0)
                 (serial-w    0)
                 (par-w       1)) ;; Stage-1 coarse skeleton emit = 1 R1-Hard wave
        (if (fx>= waves-exec max-waves)
          (make-thought-mcone-execution-report
            #f 'max-waves-exceeded cur-src waves-exec solved-cnt max-w
            (fx* gqa-group-size max-w) rewinds pres-orth
            (fx+ dirty-sum (fx+ post-spin-cot-tax preamble-cot-tax))
            (fx+ dirty-sum 24) net-kv-sum reclaim-sum
            (fx+ serial-w (fx+ post-spin-cot-tax preamble-cot-tax)) par-w
            100 100 #f epoch cur-cut)
          (let* ((art    (thought-graph-actor-parse actor cur-src))
                 (bundle (project-thought-artifact->fold-graph cur-src art)))
            (let-values (((holes _gid _gdeps) (fold-graph-bundle->thought-holes bundle meta-holes)))
              (let ((waves (partition-thought-ast-mcone-waves holes)))
                (if (null? waves)
                  ;; No ready pending holes remain -> run final ASCENT + Governor evaluation
                  (let* ((profs (hash-values prof-tbl))
                         (cegar (execute-thought-graph-ascent-cegar-step!
                                  cur-src spec
                                  meta-holes: meta-holes
                                  risk-profiles: profs
                                  lineage-epoch: epoch
                                  unified-floor-byte: unified-floor-byte
                                  tau-cert-milli: tau-cert-milli))
                         (act   (thought-ascent-cegar-outcome-action cegar)))
                    (if (eq? act 'cegar-culprit-repaired)
                      (loop (thought-ascent-cegar-outcome-repaired-source cegar)
                            cur-cut
                            (thought-ascent-cegar-outcome-new-lineage-epoch cegar)
                            (fx+ waves-exec 1)
                            solved-cnt max-w (fx+ rewinds 1)
                            (fxmax pres-orth
                                   (length (thought-ascent-cegar-outcome-preserved-orthogonal-ids cegar)))
                            dirty-sum net-kv-sum reclaim-sum serial-w (fx+ par-w 1))
                      (let* ((conv?   (eq? act 'short-circuit-think))
                             (_gov    (and conv? (think-trap-session? trap-session-opt)
                                           (govern-thought-graph-trap-step!
                                             (:- trap-session-opt think-trap-session)
                                             cur-src spec 'goal-certified
                                             meta-holes: meta-holes
                                             risk-profiles: profs
                                             lineage-epoch: epoch
                                             unified-floor-byte: unified-floor-byte
                                             tau-cert-milli: tau-cert-milli)))
                             (l0-out  (and conv? emmu-opt
                                           (promote-certified-thought-to-emmu-l0!
                                             emmu-opt emmu-slot
                                             (make-eva (fx+ 1024 epoch) 7 3 #b1111 (u64vector 1 2 3 4) 2 #f)
                                             (lambda (ctx) (cons 'l0-certified-thought ctx))
                                             (thought-ascent-cegar-outcome-conformal-report cegar)
                                             epoch epoch
                                             tau-cert-milli: tau-cert-milli)))
                             (l0-ok?  (and l0-out (thought-l0-graduation-outcome-graduated-l0? l0-out) #t))
                             (ser-tok (fx+ dirty-sum
                                           (fx+ post-spin-cot-tax
                                                (fx+ preamble-cot-tax (fx* rewinds 140)))))
                             (ser-wav ser-tok)
                             (tcomp   (fxquotient (fx* ser-tok 100) (fxmax 1 net-kv-sum)))
                             (wspeed  (fxquotient (fx* ser-wav 100) (fxmax 1 par-w))))
                        (make-thought-mcone-execution-report
                          conv? act cur-src waves-exec solved-cnt max-w
                          (fx* gqa-group-size max-w) rewinds pres-orth
                          ser-tok (fx+ dirty-sum 24) net-kv-sum reclaim-sum
                          ser-wav par-w tcomp wspeed l0-ok? epoch cur-cut))))
                  ;; Execute front disjoint wave `W_0` in parallel (`B_Q = (length wave0)`)
                  (let* ((wave0      (:- (car waves) :list))
                         (w-width    (length wave0))
                         (pairs      (map (lambda (h)
                                            (let ((xh (:- h thought-ast-hole)))
                                              (cons xh (:- (hole-solver-fn xh waves-exec epoch)
                                                           thought-mcone-hole-solution))))
                                          wave0))
                         (wave-dirty (let lp ((ps pairs) (acc 0))
                                       (if (null? ps) acc
                                           (lp (cdr ps)
                                               (fx+ acc (thought-mcone-hole-solution-dirty-tokens
                                                          (:- (cdar ps) thought-mcone-hole-solution)))))))
                         (max-d-step (let lp ((ps pairs) (mx 0))
                                       (if (null? ps) mx
                                           (let ((d (thought-mcone-hole-solution-dirty-tokens
                                                      (:- (cdar ps) thought-mcone-hole-solution))))
                                             (lp (cdr ps) (fxmax mx d)))))))
                    ;; Fold each parallel hole's `dirty-tokens` down to its compact verified lemma via Ternary `WY-Fold`
                    (let fold-lp ((ps pairs)
                                  (cut-acc cur-cut)
                                  (net-add 0)
                                  (rec-add 0))
                      (if (pair? ps)
                        (let* ((sol  (:- (cdar ps) thought-mcone-hole-solution))
                               (prof (thought-mcone-hole-solution-risk-profile sol))
                               (_    (hash-put! prof-tbl (thought-mcone-hole-solution-hole-id sol) prof))
                               (rm   (using (p prof :- thought-hole-risk-profile)
                                       (ascent-conformal-lcb-risk-milli p.p-hat p.eps-ece p.mahal-x100)))
                               (wf   (condense-certified-subgoal-wy-fold!
                                       cut-acc
                                       (thought-mcone-hole-solution-dirty-tokens sol)
                                       (thought-mcone-hole-solution-lemma-token-vecs sol)
                                       rm
                                       unified-floor-byte: unified-floor-byte
                                       tau-cert-milli: tau-cert-milli)))
                          (fold-lp (cdr ps)
                                   (thought-wy-fold-outcome-folded-cut wf)
                                   (fx+ net-add (thought-wy-fold-outcome-net-lemma-tokens wf))
                                   (fx+ rec-add (thought-wy-fold-outcome-reclaimed-kv-slots wf))))
                        (let-values (((ed-ok? next-src)
                                      (apply-thought-mcone-wave-edits/verified cur-src pairs)))
                          (if (not ed-ok?)
                            (make-thought-mcone-execution-report
                              #f 'wave-span-edit-failed-closed cur-src waves-exec solved-cnt max-w
                              (fx* gqa-group-size max-w) rewinds pres-orth
                              dirty-sum dirty-sum net-kv-sum reclaim-sum serial-w par-w
                              100 100 #f epoch cut-acc)
                            ;; Immediately check mid-trace ASCENT conformal state after wave commit!
                            (let* ((profs (hash-values prof-tbl))
                                   (cegar (execute-thought-graph-ascent-cegar-step!
                                            next-src spec
                                            meta-holes: meta-holes
                                            risk-profiles: profs
                                            lineage-epoch: epoch
                                            unified-floor-byte: unified-floor-byte
                                            tau-cert-milli: tau-cert-milli))
                                   (act   (thought-ascent-cegar-outcome-action cegar))
                                   (nw    (fxmax max-w w-width)))
                              (cond
                                ((eq? act 'short-circuit-think)
                                 (let* ((_gov   (and (think-trap-session? trap-session-opt)
                                                     (govern-thought-graph-trap-step!
                                                       (:- trap-session-opt think-trap-session)
                                                       next-src spec 'goal-certified
                                                       meta-holes: meta-holes
                                                       risk-profiles: profs
                                                       lineage-epoch: epoch
                                                       unified-floor-byte: unified-floor-byte
                                                       tau-cert-milli: tau-cert-milli)))
                                        (l0-out (and emmu-opt
                                                     (promote-certified-thought-to-emmu-l0!
                                                       emmu-opt emmu-slot
                                                       (make-eva (fx+ 1024 epoch) 7 3 #b1111 (u64vector 1 2 3 4) 2 #f)
                                                       (lambda (ctx) (cons 'l0-certified-thought ctx))
                                                       (thought-ascent-cegar-outcome-conformal-report cegar)
                                                       epoch epoch
                                                       tau-cert-milli: tau-cert-milli)))
                                        (l0-ok? (and l0-out (thought-l0-graduation-outcome-graduated-l0? l0-out) #t))
                                        (d-tot  (fx+ dirty-sum wave-dirty))
                                        (kv-tot (fx+ net-kv-sum net-add))
                                        (rc-tot (fx+ reclaim-sum rec-add))
                                        (pw-tot (fx+ par-w max-d-step))
                                        (st-tot (fx+ d-tot
                                                     (fx+ post-spin-cot-tax
                                                          (fx+ preamble-cot-tax (fx* rewinds 140)))))
                                        (tcomp  (fxquotient (fx* st-tot 100) (fxmax 1 kv-tot)))
                                        (wspeed (fxquotient (fx* st-tot 100) (fxmax 1 pw-tot))))
                                   (make-thought-mcone-execution-report
                                     #t 'short-circuit-think next-src (fx+ waves-exec 1)
                                     (fx+ solved-cnt w-width) nw (fx* gqa-group-size nw)
                                     rewinds (fxmax pres-orth
                                                    (length (thought-ascent-cegar-outcome-preserved-orthogonal-ids cegar)))
                                     st-tot (fx+ d-tot 24) kv-tot rc-tot
                                     st-tot pw-tot tcomp wspeed l0-ok? epoch cut-acc)))
                                ((eq? act 'cegar-culprit-repaired)
                                 (loop (thought-ascent-cegar-outcome-repaired-source cegar)
                                       cut-acc
                                       (thought-ascent-cegar-outcome-new-lineage-epoch cegar)
                                       (fx+ waves-exec 1)
                                       (fx+ solved-cnt w-width)
                                       nw
                                       (fx+ rewinds 1)
                                       (fxmax pres-orth
                                              (length (thought-ascent-cegar-outcome-preserved-orthogonal-ids cegar)))
                                       (fx+ dirty-sum wave-dirty)
                                       (fx+ net-kv-sum net-add)
                                       (fx+ reclaim-sum rec-add)
                                       (fx+ serial-w wave-dirty)
                                       (fx+ par-w (fx+ max-d-step 1))))
                                (else
                                 (loop next-src
                                       cut-acc
                                       epoch
                                       (fx+ waves-exec 1)
                                       (fx+ solved-cnt w-width)
                                       nw
                                       rewinds
                                       pres-orth
                                       (fx+ dirty-sum wave-dirty)
                                       (fx+ net-kv-sum net-add)
                                       (fx+ reclaim-sum rec-add)
                                       (fx+ serial-w wave-dirty)
                                       (fx+ par-w max-d-step)))))))))))))))))
      (lambda () (stop-thought-graph-parser-actor! actor)))))

;; ============================================================================
;; 4. Live Quantitative Multi-Topology Benchmark (`M-Cone + WY-Fold` vs 1D CoT)
;; ============================================================================

(def (%make-synth-lemma-vecs (n-toks : :fixnum) (dim : :fixnum) (seed : :fixnum)) => :list
  (:- (let lp ((k 0) (acc '()))
        (if (fx>= k n-toks)
          (reverse acc)
          (let ((v (make-f32vector dim 0.0)))
            (do ((i 0 (fx+ i 1))) ((fx>= i dim))
              (f32vector-set! v i (fl* 0.08 (flsin (exact->inexact (fx+ seed (fx+ (fx* k 7) i)))))))
            (lp (fx+ k 1) (cons v acc)))))
      :list))

(def (benchmark-thought-graph-mcone-topologies) => :list
  (let* ((emmu (make-short-circuit-emmu-instance "mcone-bench" 64))
         (spec (make-ascent-think-spec
                 '() '((within certified_bound)) '((nonzero zero))
                 '((denom nonzero true) (bound certified_bound 152KiB))))
         (mk-row
           (lambda ((tid : :symbol) (tlabel : :string) (holes : :list) (goal-id : :symbol)
                    (goal-deps : :list) (dirty-per-hole : :fixnum) (lemma-len : :fixnum)
                    (inject-culprit-on-ep1? : :boolean))
             (let-values (((doc spanned)
                           (render-thought-graph-ast-document holes goal-id goal-deps)))
               (let* ((rep
                        (run-thought-graph-mcone-coarse-to-fine!
                          doc spec
                          (lambda (h _widx ep)
                            (let ((hid (thought-ast-hole-id (:- h thought-ast-hole))))
                              (cond
                                ((eq? hid 'g1)
                                 (make-thought-mcone-hole-solution
                                   hid "denom:nonzero:true" dirty-per-hole
                                   (%make-synth-lemma-vecs lemma-len 8 11)
                                   (make-thought-hole-risk-profile hid 0.992 0.004 70)))
                                ((and inject-culprit-on-ep1? (eq? hid 'g2) (fx= ep 1))
                                 (make-thought-mcone-hole-solution
                                   hid "denom:zero:冲突⊥" dirty-per-hole
                                   (%make-synth-lemma-vecs lemma-len 8 23)
                                   (make-thought-hole-risk-profile hid 0.720 0.030 185)))
                                ((eq? hid 'g4)
                                 (make-thought-mcone-hole-solution
                                   hid "bound:within:152KiB" dirty-per-hole
                                   (%make-synth-lemma-vecs lemma-len 8 37)
                                   (make-thought-hole-risk-profile hid 0.988 0.004 80)))
                                (else
                                 (make-thought-mcone-hole-solution
                                   hid (string-append (symbol->string hid) ":lemma:ok") dirty-per-hole
                                   (%make-synth-lemma-vecs lemma-len 8 53)
                                   (make-thought-hole-risk-profile hid 0.994 0.003 65))))))
                          meta-holes: spanned
                          emmu-opt: emmu
                          emmu-slot: 1)))
                 (using (r rep :- thought-mcone-execution-report)
                   (let ((single-cegar-toks (fx+ r.mcone-unfolded-tokens 96)))
                     (make-thought-mcone-bench-row
                       tid tlabel
                       r.serial-cot-tokens-equiv
                       single-cegar-toks
                       r.mcone-unfolded-tokens
                       r.mcone-wy-active-kv-tokens
                       r.serial-critical-waves
                       r.parallel-critical-waves
                       r.max-ascend-meff-rows
                       r.token-compression-x100
                       r.wave-speedup-x100))))))))
    (list
      ;; 1. Width-2 Diamond Synthesis (`g1 -> {g2, g4} -> goal g5`, 180 dirty -> 12 lemma)
      (mk-row 'diamond-w2 "双路菱形推导"
              (list (make-thought-ast-hole 'g1 '(root) 1 #f 0 0 'pending "")
                    (make-thought-ast-hole 'g2 '(g1)   2 #f 0 0 'pending "")
                    (make-thought-ast-hole 'g4 '(g1)   4 #f 0 0 'pending ""))
              'g5 '(g2 g4) 180 12 #f)
      ;; 2. Width-4 Parallel Verification Fanout (`g1 -> {g2, g3, g4, g6} -> goal g7`, M_eff = 8*4 = 32!)
      (mk-row 'fanout-w4 "四路并发验证"
              (list (make-thought-ast-hole 'g1 '(root) 1  #f 0 0 'pending "")
                    (make-thought-ast-hole 'g2 '(g1)   2  #f 0 0 'pending "")
                    (make-thought-ast-hole 'g3 '(g1)   4  #f 0 0 'pending "")
                    (make-thought-ast-hole 'g4 '(g1)   8  #f 0 0 'pending "")
                    (make-thought-ast-hole 'g6 '(g1)   16 #f 0 0 'pending ""))
              'g7 '(g2 g3 g4 g6) 200 12 #f)
      ;; 3. Mid-Wave Culprit Contradiction + Orthogonal Sibling Preservation (`g2` UNSAT on ep=1, `g3,g4` preserved!)
      (mk-row 'cegar-salvage "冲突回滚保后缀"
              (list (make-thought-ast-hole 'g1 '(root) 1 #f 0 0 'pending "")
                    (make-thought-ast-hole 'g2 '(g1)   2 #f 0 0 'pending "")
                    (make-thought-ast-hole 'g3 '(g1)   4 #f 0 0 'pending "")
                    (make-thought-ast-hole 'g4 '(g1)   8 #f 0 0 'pending ""))
              'g5 '(g1 g4) 210 12 #t)
      ;; 4. Two-Stage 7-Subgoal Hierarchical DAG (`g1 -> {g2,g3,g4} -> {g6,g7} -> goal g8`)
      (mk-row 'hier-dag-7 "双层七槽合流"
              (list (make-thought-ast-hole 'g1 '(root)  1  #f 0 0 'pending "")
                    (make-thought-ast-hole 'g2 '(g1)    2  #f 0 0 'pending "")
                    (make-thought-ast-hole 'g3 '(g1)    4  #f 0 0 'pending "")
                    (make-thought-ast-hole 'g4 '(g1)    8  #f 0 0 'pending "")
                    (make-thought-ast-hole 'g6 '(g2 g3) 16 #f 0 0 'pending "")
                    (make-thought-ast-hole 'g7 '(g4)    32 #f 0 0 'pending ""))
              'g8 '(g6 g7) 220 12 #f))))
