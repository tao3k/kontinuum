;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Top-Level Domain `Reasoning` / Subdomain `temporal-causality`:
;;; Zero-Extra-Wave Semantic-Stagnation, Entropy-Plateau & Dead-Branch Governor
;;; (`reasoning/temporal-causality/think-stagnation-and-branch-governor.ss`).
;;;
;;; Bound 1-to-1 with Lean 4 `CotPathologyTurnBoundaryAndDeadBranchLaw.lean`:
;;;   - `CP-2`: Active `<think>` reasoning branch span tracker (`[branch-start, pos)`)
;;;     so refuted mid-`<think>` branches (Ascent contradiction or backtrack cut)
;;;     emit exact spans for O(1) dead-branch KV tombstoning.
;;;   - `CP-3`: Zero-extra-wave paraphrased semantic-overthinking breaker using
;;;     clause-novelty saturation + backtrack-thrash density + optional scalar
;;;     decode-step confidence margin/entropy (0 extra GPU waves, 0 private probes).
;;;   - Strictly respects `exact-lossless` firewall and `min-think-budget >= 32`.
;;;   - Strictly ZERO `server/` imports, ZERO `runtime/` imports, ZERO OS mutexes.

(import :tao3k/kontinuum/std/telemetry/objects
        "./think-convergence-governor.ss")

(export
  +tsb-default-stagnation-window+
  +tsb-default-max-backtrack-thrash+
  +tsb-default-entropy-plateau-mbits+
  (struct-out think-stagnation-policy)
  (struct-out think-stagnation-state)
  (struct-out think-stagnation-step-result)
  create-think-stagnation-policy
  create-think-stagnation-state
  think-stagnation-should-close?
  think-stagnation-observe-token!
  think-branch-open!
  think-branch-refute-active!
  think-stagnation-metrics-hash
  reset-think-stagnation-metrics!)

(declare (block) (standard-bindings) (extended-bindings))

(def +tsb-default-stagnation-window+     3)
(def +tsb-default-max-backtrack-thrash+  4)
(def +tsb-default-entropy-plateau-mbits+ 180)
(def +tsb-clause-hash-cap+               64)

(def default-think-stagnation-telemetry-sink
  (make-still-telemetry-sink
    6
    '(tsb-novel-clauses
      tsb-redundant-clauses
      tsb-stagnation-closes
      tsb-backtrack-thrash-closes
      tsb-dead-branches-refuted
      tsb-lossless-firewalls)))

(def (%tsb-tel-add! (slot : :fixnum) (delta : :fixnum := 1)) => :void
  (when (and (fx>= slot 0) (fx< slot 6) (fx> delta 0))
    (telemetry-sink-record-slot! default-think-stagnation-telemetry-sink slot delta))
  (void))

(def (%tsb-tel-ref (slot : :fixnum)) => :fixnum
  (let-values (((_c s _mx _lv)
                (telemetry-sink-read-slot default-think-stagnation-telemetry-sink slot)))
    s))

(def (reset-think-stagnation-metrics!) => :void
  (telemetry-sink-reset! default-think-stagnation-telemetry-sink)
  (void))

(def (think-stagnation-metrics-hash)
  (hash ("authority"                "reasoning/temporal-causality/think-stagnation-and-branch-governor")
        ("novel_clauses"            (%tsb-tel-ref 0))
        ("redundant_clauses"        (%tsb-tel-ref 1))
        ("stagnation_closes"        (%tsb-tel-ref 2))
        ("backtrack_thrash_closes"  (%tsb-tel-ref 3))
        ("dead_branches_refuted"    (%tsb-tel-ref 4))
        ("lossless_firewalls"       (%tsb-tel-ref 5))))

(defstruct think-stagnation-policy
  ((exact-lossless?       : :boolean)
   (min-think-budget      : :fixnum)
   (stagnation-window     : :fixnum)
   (max-backtrack-thrash  : :fixnum)
   (entropy-plateau-mbits : :fixnum)
   (boundary-grace        : :fixnum))
  transparent: #t final: #t
  id: tao3k/kontinuum/reasoning#think-stagnation-policy)

(defstruct think-stagnation-state
  ((policy               : think-stagnation-policy)
   (tokens-observed      : :fixnum)
   (clause-buf           : :string)
   (seen-hashes          : :s64vector)
   (seen-count           : :fixnum)
   (stagnation-streak    : :fixnum)
   (novel-clauses-in-win : :fixnum)
   (backtrack-cues       : :fixnum)
   (low-entropy-steps    : :fixnum)
   (branch-start-pos     : :fixnum)
   (branch-active?       : :boolean)
   (branches-refuted     : :fixnum)
   (closed?              : :boolean)
   (close-reason         : :symbol))
  transparent: #t final: #t
  id: tao3k/kontinuum/reasoning#think-stagnation-state)

(defstruct think-stagnation-step-result
  ((force-close?      : :boolean)
   (reason            : :symbol)
   (stagnation-streak : :fixnum)
   (backtrack-cues    : :fixnum)
   (novel-clauses     : :fixnum))
  transparent: #t final: #t
  id: tao3k/kontinuum/reasoning#think-stagnation-step-result)

(def (create-think-stagnation-policy
       exact-lossless?:       (exact-lossless?       : :boolean := #t)
       min-think-budget:      (min-think-budget      : :fixnum  := +tcg-min-think-budget-floor+)
       stagnation-window:     (stagnation-window     : :fixnum  := +tsb-default-stagnation-window+)
       max-backtrack-thrash:  (max-backtrack-thrash  : :fixnum  := +tsb-default-max-backtrack-thrash+)
       entropy-plateau-mbits: (entropy-plateau-mbits : :fixnum  := +tsb-default-entropy-plateau-mbits+)
       boundary-grace:        (boundary-grace        : :fixnum  := +tcg-default-boundary-grace+))
  => think-stagnation-policy
  (make-think-stagnation-policy
    exact-lossless?
    (fxmax +tcg-min-think-budget-floor+ min-think-budget)
    (fxmax 2 stagnation-window)
    (fxmax 0 max-backtrack-thrash)
    (fxmax 0 entropy-plateau-mbits)
    (fxmax 1 boundary-grace)))

(def (create-think-stagnation-state (pol : think-stagnation-policy))
  => think-stagnation-state
  (make-think-stagnation-state
    pol 0 "" (make-s64vector +tsb-clause-hash-cap+ 0) 0 0 1 0 0 -1 #f 0 #f 'active))

;; Bit-identical to Lean 4 `shouldCloseOnSemanticStagnation` (`CP-3`).
(def (think-stagnation-should-close?
       (exact-lossless? : :boolean)
       (min-think-budget : :fixnum)
       (stagnation-window : :fixnum)
       (max-backtrack-thrash : :fixnum)
       (boundary-grace : :fixnum)
       (think-tokens : :fixnum)
       (stagnation-streak : :fixnum)
       (novel-clauses-in-win : :fixnum)
       (backtrack-cues : :fixnum)
       (at-sentence-boundary? : :boolean)
       (has-close-token? : :boolean)
       (in-thinking? : :boolean))
  => :boolean
  (cond
    ((or (not in-thinking?) (not has-close-token?) exact-lossless?) #f)
    ((fx< think-tokens min-think-budget) #f)
    (else
     (let ((plateau? (and (fx= novel-clauses-in-win 0)
                          (fx>= stagnation-streak stagnation-window)))
           (thrash?  (and (fx> max-backtrack-thrash 0)
                          (fx>= backtrack-cues max-backtrack-thrash)))
           (grace?   (and (fx= novel-clauses-in-win 0)
                          (fx>= stagnation-streak (fx+ stagnation-window boundary-grace)))))
       (or (and at-sentence-boundary? (or plateau? thrash?)) grace?)))))

;; Case-folded alphanumeric bag fingerprint (catches paraphrased clauses that
;; permute punctuation/filler words without repeating verbatim token IDs).
(def (%clause-content-sig (s : :string)) => :fixnum
  (let ((n (string-length s)))
    (let lp ((i 0) (acc 2166136261) (word 0) (wlen 0))
      (if (fx>= i n)
        (if (fx>= wlen 3) (fxand #x3FFFFFFF (fxxor acc word)) (fxand #x3FFFFFFF acc))
        (let* ((c  (string-ref s i))
               (ci (char->integer c)))
          (cond
            ((and (fx>= ci 65) (fx<= ci 90))
             (lp (fx+ i 1) acc (fxand #x3FFFFFFF (fx+ (fx* word 33) (fx+ ci 32))) (fx+ wlen 1)))
            ((or (and (fx>= ci 97) (fx<= ci 122))
                 (and (fx>= ci 48) (fx<= ci 57))
                 (fx>= ci 128))
             (lp (fx+ i 1) acc (fxand #x3FFFFFFF (fx+ (fx* word 33) ci)) (fx+ wlen 1)))
            (else
             (let ((nacc (if (fx>= wlen 3) (fxand #x3FFFFFFF (fxxor acc word)) acc)))
               (lp (fx+ i 1) nacc 0 0)))))))))

(def (%str-has-ci-prefix? (s : :string) (pat : :string)) => :boolean
  (let ((sn (string-length s))
        (pn (string-length pat)))
    (if (fx< sn pn)
      #f
      (let lp ((i 0))
        (if (fx> (fx+ i pn) sn)
          #f
          (let m ((j 0))
            (if (fx>= j pn)
              #t
              (let ((sc (char-downcase (string-ref s (fx+ i j))))
                    (pc (string-ref pat j)))
                (if (char=? sc pc)
                  (m (fx+ j 1))
                  (lp (fx+ i 1)))))))))))

(def (%clause-is-recheck-or-backtrack? (s : :string)) => :boolean
  (or (%str-has-ci-prefix? s "wait")
      (%str-has-ci-prefix? s "double-check")
      (%str-has-ci-prefix? s "double check")
      (%str-has-ci-prefix? s "re-check")
      (%str-has-ci-prefix? s "verify again")
      (%str-has-ci-prefix? s "actually,")
      (%str-has-ci-prefix? s "hold on")
      (%str-has-ci-prefix? s "let me check")
      (%str-has-ci-prefix? s "重新检查")
      (%str-has-ci-prefix? s "等一下")))

(def (%sig-seen? (tbl : :s64vector) (cnt : :fixnum) (sig : :fixnum)) => :boolean
  (let lp ((i 0))
    (cond
      ((fx>= i cnt) #f)
      ((= (s64vector-ref tbl i) sig) #t)
      (else (lp (fx+ i 1))))))

(def (think-branch-open! (st : think-stagnation-state) (pos : :fixnum)) => :void
  (using (s st :- think-stagnation-state)
    (set! s.branch-start-pos (fxmax 0 pos))
    (set! s.branch-active? #t))
  (void))

;; Marks the active reasoning sub-branch `[branch-start-pos, cut-pos)` as refuted
;; and opens the next clean branch at `cut-pos`. Returns `(values refuted? start end)`.
(def (think-branch-refute-active! (st : think-stagnation-state) (cut-pos : :fixnum))
  (using (s st :- think-stagnation-state)
    (if (and s.branch-active? (fx> cut-pos s.branch-start-pos))
      (let ((b0 s.branch-start-pos)
            (b1 cut-pos))
        (set! s.branch-start-pos b1)
        (set! s.branches-refuted (fx+ s.branches-refuted 1))
        (%tsb-tel-add! 4 1)
        (values #t b0 b1))
      (begin
        (set! s.branch-start-pos (fxmax 0 cut-pos))
        (set! s.branch-active? #t)
        (values #f -1 -1)))))

;; Observes one decoded `<think>` token with optional scalar step entropy (`-1` if absent).
;; Strictly ZERO extra GPU waves.
(def (think-stagnation-observe-token!
       (st : think-stagnation-state)
       (piece : :string)
       (kv-pos : :fixnum := -1)
       step-entropy-mbits: (step-entropy-mbits : :fixnum := -1)
       has-close-token?:   (has-close-token?   : :boolean := #t))
  => think-stagnation-step-result
  (using ((s st :- think-stagnation-state)
          (p s.policy :- think-stagnation-policy))
    (if s.closed?
      (make-think-stagnation-step-result #f s.close-reason s.stagnation-streak s.backtrack-cues s.novel-clauses-in-win)
      (begin
        (set! s.tokens-observed (fx+ s.tokens-observed 1))
        (when (and (not s.branch-active?) (fx>= kv-pos 0))
          (set! s.branch-start-pos kv-pos)
          (set! s.branch-active? #t))
        (when (and (fx>= step-entropy-mbits 0)
                   (fx<= step-entropy-mbits p.entropy-plateau-mbits))
          (set! s.low-entropy-steps (fx+ s.low-entropy-steps 1)))
        (let* ((buf  (string-append s.clause-buf piece))
               (bnd? (think-piece-sentence-boundary? piece)))
          (if (not bnd?)
            (begin
              (set! s.clause-buf (if (fx> (string-length buf) 256)
                                   (substring buf (fx- (string-length buf) 256) (string-length buf))
                                   buf))
              (make-think-stagnation-step-result #f 'active s.stagnation-streak s.backtrack-cues s.novel-clauses-in-win))
            (let* ((sig     (%clause-content-sig buf))
                   (seen?   (%sig-seen? s.seen-hashes s.seen-count sig))
                   (rechk?  (%clause-is-recheck-or-backtrack? buf))
                   (low-e?  (and (fx>= step-entropy-mbits 0)
                                 (fx>= s.low-entropy-steps (fxmax 4 (fxquotient p.min-think-budget 4))))))
              (set! s.clause-buf "")
              (when (and (fx>= kv-pos 0) (not rechk?))
                (set! s.branch-start-pos (fx+ kv-pos 1)))
              (when rechk?
                (set! s.backtrack-cues (fx+ s.backtrack-cues 1)))
              (if (or seen? rechk? low-e?)
                (begin
                  (%tsb-tel-add! 1 1)
                  (set! s.stagnation-streak (fx+ s.stagnation-streak 1))
                  (set! s.novel-clauses-in-win 0))
                (begin
                  (%tsb-tel-add! 0 1)
                  (when (fx< s.seen-count +tsb-clause-hash-cap+)
                    (s64vector-set! s.seen-hashes s.seen-count sig)
                    (set! s.seen-count (fx+ s.seen-count 1)))
                  (set! s.stagnation-streak 0)
                  (set! s.novel-clauses-in-win 1)))
              (let ((force? (think-stagnation-should-close?
                              p.exact-lossless? p.min-think-budget
                              p.stagnation-window p.max-backtrack-thrash p.boundary-grace
                              s.tokens-observed s.stagnation-streak
                              s.novel-clauses-in-win s.backtrack-cues
                              #t has-close-token? #t)))
                (when (and p.exact-lossless?
                           (or (and (fx= s.novel-clauses-in-win 0)
                                    (fx>= s.stagnation-streak p.stagnation-window))
                               (and (fx> p.max-backtrack-thrash 0)
                                    (fx>= s.backtrack-cues p.max-backtrack-thrash))))
                  (%tsb-tel-add! 5 1))
                (if force?
                  (let ((rsn (if (and (fx> p.max-backtrack-thrash 0)
                                      (fx>= s.backtrack-cues p.max-backtrack-thrash))
                               (begin (%tsb-tel-add! 3 1) 'backtrack-thrash-collapsed)
                               (begin (%tsb-tel-add! 2 1) 'semantic-stagnation-plateau))))
                    (set! s.closed? #t)
                    (set! s.close-reason rsn)
                    (make-think-stagnation-step-result #t rsn s.stagnation-streak s.backtrack-cues s.novel-clauses-in-win))
                  (make-think-stagnation-step-result #f 'active s.stagnation-streak s.backtrack-cues s.novel-clauses-in-win))))))))))
