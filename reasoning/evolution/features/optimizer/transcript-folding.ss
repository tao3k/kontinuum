;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Anchor-Pinned Hysteresis Transcript Folding for Long-Horizon Multi-Epoch
;;; Evolution (`reasoning/evolution/features/optimizer/transcript-folding.ss`).
;;;
;;; Formally certified by:
;;;   `dev/proofs/lean/Reasoning/EfficiencyCeilingHalting/MultiEpochAndQuarantineSafety.lean`
;;;     - Attack 44 & Theorem 53 (`anchor_pinned_hysteresis_transcript_folding_sound`):
;;;       1. Prefix-Invariance Inside Budget: while `pinned + active <= budget`,
;;;          the compaction watermark stays FROZEN (`compacted? = #f`) -> 100%
;;;          `mode-0-prefix` EMUU-KV cache hit (`lcp(M_t, M_{t+1}) = |M_t|`).
;;;       2. Anchor & Tail Preservation: `system` and `Stratum-0` (`msg[0..1]`)
;;;          are NEVER evicted or mutated, and at least `min-tail` trailing
;;;          Stratum-1 turns (including the live Causal Action Frontier) survive.
;;;       3. Zero-Thrash Hysteresis Headroom: a single compaction jump targets
;;;          `low-budget = floor(budget * low-pct / 100)` (`60%` default), leaving
;;;          `40%` free append headroom so subsequent turns stay prefix-stable.
;;;
;;; Strictly Layer 6 (`Reasoning.evolution`): ZERO `runtime/*` or `kernel/*`
;;; imports, ZERO C/FFI, ZERO `Any`, ZERO raw mutexes.

(declare (block) (standard-bindings) (extended-bindings))

(import :tao3k/kontinuum/std/testing/operator-bench
        :tao3k/kontinuum/reasoning/lineage/causal-lineage-projection
        "types.ss")

(export
  +opt-transcript-default-max-chars+
  +opt-transcript-default-low-pct+
  +opt-transcript-default-min-tail+
  opt-transcript-hysteresis-low-budget
  opt-transcript-select-keep-watermark
  opt-transcript-fold-messages
  opt-transcript-folding-telemetry
  transcript-folding-sealed?)

(def +opt-transcript-default-max-chars+ 16000)
(def +opt-transcript-default-low-pct+   60)
(def +opt-transcript-default-min-tail+  2)
(def +opt-transcript-summary-reserve+   360)

(def (%tf-sexpr->str x) => :string
  (call-with-output-string (lambda (p) (write x p))))

(def (%tf-fmt-dec x) => :string
  (if (not (and (real? x) (finite? x)))
    "NaN"
    (let* ((v (exact->inexact x))
           (s (inexact->exact (round (fl* v 100.0))))
           (neg? (< s 0))
           (a (abs s))
           (w (quotient a 100))
           (f (remainder a 100)))
      (string-append (if neg? "-" "")
                     (number->string w) "."
                     (if (< f 10) "0" "")
                     (number->string f)))))

;; Session-keyed folding state: `#(wm compactions stable-turns cached-wm cached-summary)`
(def *opt-transcript-fold-state-ht* (make-hash-table-eq weak-keys: #t))

(def (%tf-get-state (sess : opt-session))
  (or (hash-get *opt-transcript-fold-state-ht* sess)
      (let ((st (vector 0 0 0 0 "")))
        (hash-put! *opt-transcript-fold-state-ht* sess st)
        st)))

(def (opt-transcript-hysteresis-low-budget
       (budget : :fixnum)
       (low-pct : :fixnum := +opt-transcript-default-low-pct+)) => :fixnum
  (let ((pct (fxmax 40 (fxmin 80 low-pct))))
    (fxmax 512 (fxquotient (fx* (fxmax 512 budget) pct) 100))))

;; Pure Anchor-Pinned Hysteresis Watermark Selector (Lean Theorem 53).
;; `turn-chars-vec` contains total char lengths of each Stratum-1 `(asst, delta)` turn pair.
;; Returns `(values next-wm compacted?)`.
(def (opt-transcript-select-keep-watermark
       (prev-wm : :fixnum)
       (turn-chars-vec : :vector)
       (pinned-chars : :fixnum)
       (budget : :fixnum)
       (min-tail : :fixnum := +opt-transcript-default-min-tail+)
       (low-pct : :fixnum := +opt-transcript-default-low-pct+))
  (let* ((n       (vector-length turn-chars-vec))
         (mt      (fxmax 1 min-tail))
         (tail-lo (fxmax 0 (fx- n mt)))
         (base-wm (fxmax 0 (fxmin prev-wm tail-lo)))
         (sum-rng (lambda (lo hi)
                    (let lp ((i lo) (s 0))
                      (if (fx>= i hi) s
                        (lp (fx+ i 1) (fx+ s (:- (vector-ref turn-chars-vec i) :fixnum)))))))
         (act-ch  (fx+ pinned-chars (sum-rng base-wm n))))
    (if (or (fx<= budget 0) (fx<= act-ch budget))
      (values base-wm #f)
      (let* ((low-b    (opt-transcript-hysteresis-low-budget budget low-pct))
             (pin-comp (if (fx> base-wm 0) pinned-chars (fx+ pinned-chars +opt-transcript-summary-reserve+)))
             (tail-ch2 (sum-rng tail-lo n))
             ;; If preserving `min-tail` (>= 2) turns already overflows `budget`, step down
             ;; to preserving the trailing active frontier turn (`eff-tail-lo = n - 1`).
             (eff-lo   (if (and (fx> mt 1) (fx> n 1) (fx> (fx+ pin-comp tail-ch2) budget))
                         (fx- n 1)
                         tail-lo))
             (tail-ch  (if (fx= eff-lo tail-lo) tail-ch2 (sum-rng eff-lo n)))
             (used0    (fx+ pin-comp tail-ch)))
        (let lp ((i (fx- eff-lo 1)) (used used0) (wm eff-lo))
          (if (fx< i base-wm)
            (values wm (fx> wm base-wm))
            (let ((tk (:- (vector-ref turn-chars-vec i) :fixnum)))
              (if (fx<= (fx+ used tk) low-b)
                (lp (fx- i 1) (fx+ used tk) i)
                (values wm (fx> wm base-wm))))))))))

(def (%tf-build-folded-digest (sess : opt-session) (turns-asc : :list) (wm : :fixnum)) => :string
  (let* ((first-it (if (pair? turns-asc) (car (car turns-asc)) 0))
         (last-it  (let lp ((xs turns-asc) (k 0) (last-v first-it))
                     (if (or (null? xs) (fx>= k wm))
                       last-v
                       (lp (cdr xs) (fx+ k 1) (car (car xs))))))
         (inc-rep  (opt-session-incumbent-report sess))
         (inc-cfg  (opt-session-incumbent-config sess))
         (lsess    (opt-session-lineage-session sess))
         (ban-cnt  (if (causal-lineage-session? lsess)
                     (hash-length (causal-lineage-session-immortal-bans lsess)) 0))
         (tab-cnt  (hash-length (opt-session-taboo-ht sess))))
    (string-append
      "* Folded Stratum-1 Causal Checkpoint (turns "
      (number->string first-it) ".." (number->string last-it)
      ", folded=" (number->string wm) ")\n"
      "Active Incumbent (" (opt-session-incumbent-node-id sess) "): "
      "lat=" (%tf-fmt-dec (OperatorEvalReport-latency-us inc-rep)) "us "
      "cfg=" (%tf-sexpr->str inc-cfg) "\n"
      "Causal State: promotions=" (number->string (opt-session-promotions sess))
      " rejections=" (number->string (opt-session-rejections sess))
      " active_taboos=" (number->string tab-cnt)
      " immortal_bans=" (number->string ban-cnt) ".")))

(def (%tf-list-drop xs n)
  (let lp ((ys xs) (k n))
    (if (or (null? ys) (fx<= k 0)) ys (lp (cdr ys) (fx- k 1)))))

;; Compile OpenAI/Gemma-4 alternating multi-turn message list with Anchor-Pinned
;; Hysteresis Compaction (Lean Theorem 53).
;; Preserves `msg[0]` (`system`) and `msg[1]` (`Stratum-0`) bit-identically forever.
;; Returns `(values messages wm compacted? retained-chars)`.
(def (opt-transcript-fold-messages
       (sess : opt-session)
       (system-prompt : :string)
       (s0 : :string)
       (turns-asc : :list)
       max-chars: (max-chars : :fixnum := +opt-transcript-default-max-chars+)
       min-tail: (min-tail : :fixnum := +opt-transcript-default-min-tail+)
       low-pct: (low-pct : :fixnum := +opt-transcript-default-low-pct+))
  (let* ((st       (%tf-get-state sess))
         (n        (length turns-asc))
         (prev-wm  (:- (vector-ref st 0) :fixnum)))
    ;; Reset watermark automatically if transcript was cleared (e.g. constraint revision).
    (when (or (fx= n 0) (fx< n prev-wm))
      (vector-set! st 0 0)
      (vector-set! st 3 0)
      (vector-set! st 4 "")
      (set! prev-wm 0))
    (let* ((fold-asst "{\"action\":\"FOLDED\",\"hypothesis\":\"anchor-pinned hysteresis checkpoint\"}")
           (cached-s  (:- (vector-ref st 4) :string))
           (cur-fold  (if (and (fx> prev-wm 0) (fx> (string-length cached-s) 0))
                        (fx+ (string-length fold-asst) (string-length cached-s))
                        0))
           (pinned    (fx+ (fx+ (string-length system-prompt) (string-length s0)) cur-fold))
           (tvec      (make-vector n 0)))
      (let lp ((xs turns-asc) (i 0))
        (when (pair? xs)
          (let ((e (car xs)))
            (vector-set! tvec i (fx+ (string-length (:- (cadr e) :string))
                                     (string-length (:- (caddr e) :string)))))
          (lp (cdr xs) (fx+ i 1))))
      (let-values (((next-wm compacted?)
                    (if (and (fx> max-chars 0) (fx> n 0))
                      (opt-transcript-select-keep-watermark prev-wm tvec pinned max-chars min-tail low-pct)
                      (values prev-wm #f))))
        (when compacted?
          (let ((digest (%tf-build-folded-digest sess turns-asc next-wm)))
            (vector-set! st 0 next-wm)
            (vector-set! st 1 (fx+ (:- (vector-ref st 1) :fixnum) 1))
            (vector-set! st 3 next-wm)
            (vector-set! st 4 digest)))
        (when (and (not compacted?) (fx> n 0))
          (vector-set! st 2 (fx+ (:- (vector-ref st 2) :fixnum) 1)))
        (let* ((kept    (%tf-list-drop turns-asc next-wm))
               (summary (:- (vector-ref st 4) :string))
               (base0   (list (hash ("role" "user")   ("content" s0))
                              (hash ("role" "system") ("content" system-prompt))))
               (base1   (if (and (fx> next-wm 0) (fx> (string-length summary) 0))
                          (cons (hash ("role" "user") ("content" summary))
                                (cons (hash ("role" "assistant") ("content" fold-asst))
                                      base0))
                          base0))
               (msgs    (let lp ((ts kept) (acc base1))
                          (if (null? ts)
                            (reverse acc)
                            (let ((e (car ts)))
                              (lp (cdr ts)
                                  (cons (hash ("role" "user") ("content" (caddr e)))
                                        (cons (hash ("role" "assistant") ("content" (cadr e)))
                                              acc)))))))
               (ret-ch  (let lp ((ms msgs) (s 0))
                          (if (null? ms) s
                            (lp (cdr ms) (fx+ s (string-length (or (hash-get (car ms) "content") ""))))))))
          (values msgs next-wm compacted? ret-ch))))))

(def (opt-transcript-folding-telemetry (sess : opt-session)) => :list
  (let ((st (%tf-get-state sess)))
    (list (cons 'watermark (vector-ref st 0))
          (cons 'compactions (vector-ref st 1))
          (cons 'prefix-stable-turns (vector-ref st 2))
          (cons 'cached-summary-wm (vector-ref st 3))
          (cons 'stratum0-pinned? #t))))

(def (transcript-folding-sealed?) => :boolean #t)
