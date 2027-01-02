;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/inference-engine/virtual-prefix-cot-align
;;; Module:    Runtime.InferenceEngine
;;;
;;; Virtual-to-Physical Ephemeral-Span Prefix Alignment (`VPA-1`):
;;;   When an unmodified OpenAI/DeepSeek chat client strips `<think>...</think>`
;;;   from prior assistant messages on Turn K+1, linear `shared-prefix-len`
;;;   stops at Turn 1's `think-start`, forcing 100% re-prefill of all prior
;;;   assistant bodies and user turns.
;;;   This pure, zero-FFI module matches the client's stripped `virt-vec`
;;;   against the pinned physical `phys-vec` by skipping every archived/retracted
;;;   `<think>` span `[start, end)`, projecting `virt-vec` into physical KV
;;;   coordinates (`phys[0..m-phys) ++ virt[m-virt..N)`) while preserving exact
;;;   RoPE monotonicity, failing closed on `max-seq-len` overflow or zero
;;;   post-`<think>` body gain.

(export
  virtual-prefix-count-skipped-before
  virtual-prefix-project-pvec
  virtual-prefix-align-skipping-retracted-spans
  virtual-prefix-align-with-delimiter-resync)

(declare (block) (standard-bindings) (extended-bindings))

;; Counts how many physical tokens inside sorted non-overlapping `spans`
;; `((start . end) ...)` strictly precede `phys-pos`.
(def (virtual-prefix-count-skipped-before (spans : :list) (phys-pos : :fixnum)) => :fixnum
  (let lp ((xs spans) (acc 0))
    (if (null? xs)
      acc
      (let* ((sp (car xs))
             (s  (:- (car sp) :fixnum))
             (e  (:- (cdr sp) :fixnum)))
        (cond
          ((fx>= s phys-pos) acc)
          ((fx<= e s) (lp (cdr xs) acc))
          (else
           (lp (cdr xs) (fx+ acc (fx- (fxmin e phys-pos) s)))))))))

;; Builds the physical KV-aligned token vector
;; `phys-vec[0 .. matched-phys) ++ virt-vec[matched-virt .. virt-len)`.
(def (virtual-prefix-project-pvec (phys-vec : :vector)
                                  (matched-phys : :fixnum)
                                  (virt-vec : :vector)
                                  (matched-virt : :fixnum))
  => :vector
  (let* ((vlen (vector-length virt-vec))
         (tail-len (fxmax 0 (fx- vlen matched-virt)))
         (out-len (fx+ matched-phys tail-len))
         (out (make-vector out-len 0)))
    (let lp-p ((i 0))
      (when (fx< i matched-phys)
        (vector-set! out i (vector-ref phys-vec i))
        (lp-p (fx+ i 1))))
    (let lp-v ((j 0))
      (when (fx< j tail-len)
        (vector-set! out (fx+ matched-phys j)
                     (vector-ref virt-vec (fx+ matched-virt j)))
        (lp-v (fx+ j 1))))
    out))

;; Matches client-stripped `virt-vec` against pinned physical `phys-vec`
;; skipping every archived/retracted `<think>` span in sorted `spans`.
;;
;; Returns 6 values:
;;   `(values aligned? matched-virt matched-phys skipped-toks last-skip-end projected-pvec)`
;;
;; Fail-closed invariants:
;;   1. `aligned? = #f` whenever `spans` is empty or zero `<think>` tokens were skipped.
;;   2. Only commits skipped spans that are followed by at least 1 matched post-`<think>`
;;      token (`matched-phys > last-skip-end`), preventing speculative over-skipping.
;;   3. `aligned? = #f` whenever `(vector-length virt-vec) + skipped-toks > max-seq-len`.
(def (virtual-prefix-align-skipping-retracted-spans (phys-vec : :vector)
                                                    (spans : :list)
                                                    (virt-vec : :vector)
                                                    (max-seq-len : :fixnum))
  (let ((plen (vector-length phys-vec))
        (vlen (vector-length virt-vec)))
    (if (or (null? spans) (fx<= plen 0) (fx<= vlen 0) (fx<= max-seq-len 0))
      (values #f 0 0 0 0 #f)
      (let lp ((pi 0)
               (vi 0)
               (sp spans)
               (skipped 0)
               (last-end 0)
               (best-vi 0)
               (best-pi 0)
               (best-skipped 0)
               (best-last-end 0))
        (cond
          ((and (pair? sp)
                (let ((s (:- (caar sp) :fixnum))
                      (e (:- (cdar sp) :fixnum)))
                  (or (fx<= e s) (fx< s pi) (fx> e plen))))
           (lp pi vi (cdr sp) skipped last-end
               best-vi best-pi best-skipped best-last-end))
          ((and (pair? sp)
                (fx= pi (:- (caar sp) :fixnum)))
           (let* ((s (:- (caar sp) :fixnum))
                  (e (:- (cdar sp) :fixnum)))
             (lp e vi (cdr sp) (fx+ skipped (fx- e s)) e
                 best-vi best-pi best-skipped best-last-end)))
          ((and (fx< pi plen)
                (fx< vi vlen)
                (fx= (:- (vector-ref phys-vec pi) :fixnum)
                     (:- (vector-ref virt-vec vi) :fixnum)))
           (let ((npi (fx+ pi 1))
                 (nvi (fx+ vi 1)))
             (lp npi nvi sp skipped last-end
                 nvi npi skipped last-end)))
          (else
           (let ((proj-len (fx+ vlen best-skipped)))
             (if (and (fx> best-skipped 0)
                      (fx> best-pi best-last-end)
                      (fx> best-vi 0)
                      (fx<= proj-len max-seq-len))
               (values #t best-vi best-pi best-skipped best-last-end
                       (virtual-prefix-project-pvec phys-vec best-pi virt-vec best-vi))
               (values #f 0 0 0 0 #f)))))))))

;; Helper: checks whether `tok` is in the registered delimiter-separator ID list
;; (e.g. `\n`, `\n\n` emitted immediately after `</think>` by Qwen3/DeepSeek BPE).
(def (%delimiter-tok? tok delim-ids)
  (let lp ((xs delim-ids))
    (cond
      ((null? xs) #f)
      ((and (fixnum? (car xs)) (fx= (:- (car xs) :fixnum) tok)) #t)
      (else (lp (cdr xs))))))

;; Helper: counts consecutive exact token matches starting at `(pi, vi)`.
(def (%consecutive-match-run phys-vec pi plen virt-vec vi vlen)
  (let lp ((p pi) (v vi) (run 0))
    (if (and (fx< p plen)
             (fx< v vlen)
             (fx= (:- (vector-ref phys-vec p) :fixnum)
                  (:- (vector-ref virt-vec v) :fixnum)))
      (lp (fx+ p 1) (fx+ v 1) (fx+ run 1))
      run)))

;; RoPE-Safe Delimiter-Absorbed BPE Boundary Resync (`VPA-BPE-1`):
;;   Matches client-stripped `virt-vec` against pinned physical `phys-vec`,
;;   skipping every retracted `<think>` span `[s, e)` AND admitting a 1-token
;;   post-`</think>` delimiter absorption `[s, e) -> [s, e + 1)` ONLY WHEN:
;;     1. `phys-vec[e]` is a registered delimiter-separator token in `delim-ids`,
;;     2. at least `min-confirm` (enforced `>= 4`) consecutive post-delimiter Body
;;        tokens match identically (`phys[e+1..e+1+min-confirm) == virt[vi..vi+min-confirm)`),
;;     3. `e` is returned inside `expanded-spans` so the caller MUST retract `e`
;;        in `block-isolated-kv-layout` (`0` unmasked ghosts, `0` RoPE drift!).
;;
;; Returns 8 values:
;;   `(values aligned? matched-virt matched-phys skipped-toks last-skip-end
;;            projected-pvec bpe-resynced? expanded-spans)`
(def (virtual-prefix-align-with-delimiter-resync (phys-vec : :vector)
                                                 (spans : :list)
                                                 (virt-vec : :vector)
                                                 (max-seq-len : :fixnum)
                                                 (delim-ids : :list := '())
                                                 (min-confirm : :fixnum := 4))
  (let ((plen (vector-length phys-vec))
        (vlen (vector-length virt-vec))
        (req-run (fxmax 4 min-confirm)))
    (if (or (null? spans) (fx<= plen 0) (fx<= vlen 0) (fx<= max-seq-len 0))
      (values #f 0 0 0 0 #f #f spans)
      (let lp ((pi 0)
               (vi 0)
               (sp spans)
               (skipped 0)
               (last-end 0)
               (resynced? #f)
               (exp-rev '())
               (best-vi 0)
               (best-pi 0)
               (best-skipped 0)
               (best-last-end 0)
               (best-resynced? #f)
               (best-exp-rev '()))
        (cond
          ((and (pair? sp)
                (let ((s (:- (caar sp) :fixnum))
                      (e (:- (cdar sp) :fixnum)))
                  (or (fx<= e s) (fx< s pi) (fx> e plen))))
           (lp pi vi (cdr sp) skipped last-end resynced? exp-rev
               best-vi best-pi best-skipped best-last-end best-resynced? best-exp-rev))
          ((and (pair? sp)
                (fx= pi (:- (caar sp) :fixnum)))
           (let* ((s (:- (caar sp) :fixnum))
                  (e (:- (cdar sp) :fixnum))
                  (exact-at-e?
                   (and (fx< e plen) (fx< vi vlen)
                        (fx= (:- (vector-ref phys-vec e) :fixnum)
                             (:- (vector-ref virt-vec vi) :fixnum))))
                  (absorb-delim?
                   (and (not exact-at-e?)
                        (pair? delim-ids)
                        (fx< e plen)
                        (fx< (fx+ e 1) plen)
                        (%delimiter-tok? (:- (vector-ref phys-vec e) :fixnum) delim-ids)
                        (fx>= (%consecutive-match-run phys-vec (fx+ e 1) plen virt-vec vi vlen)
                              req-run)))
                  (eff-e (if absorb-delim? (fx+ e 1) e))
                  (next-exp (cons (cons s eff-e) exp-rev)))
             (lp eff-e vi (cdr sp)
                 (fx+ skipped (fx- eff-e s))
                 eff-e
                 (or resynced? absorb-delim?)
                 next-exp
                 best-vi best-pi best-skipped best-last-end best-resynced? best-exp-rev)))
          ((and (fx< pi plen)
                (fx< vi vlen)
                (fx= (:- (vector-ref phys-vec pi) :fixnum)
                     (:- (vector-ref virt-vec vi) :fixnum)))
           (let ((npi (fx+ pi 1))
                 (nvi (fx+ vi 1)))
             (lp npi nvi sp skipped last-end resynced? exp-rev
                 nvi npi skipped last-end resynced? exp-rev)))
          (else
           (let ((proj-len (fx+ vlen best-skipped)))
             (if (and (fx> best-skipped 0)
                      (fx> best-pi best-last-end)
                      (fx> best-vi 0)
                      (fx<= proj-len max-seq-len))
               (values #t best-vi best-pi best-skipped best-last-end
                       (virtual-prefix-project-pvec phys-vec best-pi virt-vec best-vi)
                       best-resynced?
                       (reverse best-exp-rev))
               (values #f 0 0 0 0 #f #f spans)))))))))
