;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/inference-context/features/memory-bench/bench-org-document-adapter
;;;
;;; Thin External Benchmark Format Adapter (Strictly OUTSIDE Core `org-gql-context/`):
;;;   Maps ANY `ics-memory-bench-session` (conversational dialogue, code/doc
;;;   session, or sequential web-agent state trace) into a universal, domain-
;;;   agnostic `ics-org-fold-document` (`L0 -> L1 -> L2`) consumed by the SINGLE
;;;   unified memory engine `unified-org-fold-memory.ss`!

(import (only-in :std/list/list filter)
        (only-in :std/string/misc string-trim string-join)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops str-find-sub)
        (only-in :tao3k/kontinuum/reasoning/temporal-causality/epistemic-multilingual-structural-atoms
                 epistemic-estimate-calibrated-bpe-tokens)
        (only-in :tao3k/kontinuum/reasoning/temporal-causality/epistemic-state-action-causal-monoid
                 causal-state-diff-lists)
        "../org-gql-context/memory-bench-adapter.ss"
        "../org-gql-context/unified-org-fold-memory.ss"
        "./types.ss"
        "./lmev2-dom-control-extractor.ss")

(export
  bench-session->unified-org-document)

(declare (block) (standard-bindings) (extended-bindings))

(def (%parse-field (txt : :string) (prefix : :string) (delim : :string)) => :string
  (let* ((tl (string-length txt))
         (pl (string-length prefix))
         (dl (string-length delim))
         (p  (str-find-sub txt prefix)))
    (if (not (and (fixnum? p) (fx>= p 0)))
      ""
      (let ((start (fx+ p pl)))
        (if (fx= dl 0)
          (string-trim (substring txt start tl))
          (let ((e (str-find-sub txt delim start)))
            (if (and (fixnum? e) (fx>= e start))
              (string-trim (substring txt start e))
              (string-trim (substring txt start tl)))))))))

(def (%extract-page-title (lines : :list) (url : :string)) => :string
  (let lp ((ls lines))
    (cond
      ((null? ls) url)
      ((and (fx>= (string-length (car ls)) 11)
            (string-ci=? (substring (car ls) 0 11) "RootWebArea"))
       (let* ((rest (string-trim (substring (car ls) 11 (string-length (car ls)))))
              (clean (if (and (fx> (string-length rest) 0) (char=? (string-ref rest 0) #\'))
                       (let ((q2 (let f ((j 1)) (cond ((fx>= j (string-length rest)) (string-length rest)) ((char=? (string-ref rest j) #\') j) (else (f (fx+ j 1)))))))
                         (string-trim (substring rest 1 q2)))
                       rest)))
         (if (fx> (string-length url) 0)
           (string-append clean " | " url)
           clean)))
      (else (lp (cdr ls))))))

(def (%session-est-tokens (s : ics-memory-bench-session)) => :integer
  (let lp ((ts (ics-memory-bench-session-turns s)) (tot 0))
    (if (null? ts)
      (max 1 tot)
      (lp (cdr ts)
          (+ tot 2
             (epistemic-estimate-calibrated-bpe-tokens (car (car ts)))
             (epistemic-estimate-calibrated-bpe-tokens (cdr (car ts))))))))

;;; Pure format adapter: translates an `ics-memory-bench-session` into a generic
;;; lossless `ics-org-fold-document` (`L0 -> L1 -> L2`) without polluting core
;;; `org-gql-context/` with dataset-specific field markers or ARIA syntax!
(def (bench-session->unified-org-document (sess : ics-memory-bench-session)) => ics-org-fold-document
  (let* ((sid   (ics-memory-bench-session-session-id sess))
         (ts    (ics-memory-bench-session-valid-from-ts sess))
         (dstr  (ics-memory-bench-session-date-str sess))
         (ten   (ics-memory-bench-session-tenant sess))
         (tags  (ics-memory-bench-session-tags sess))
         (turns (ics-memory-bench-session-turns sess))
         (toks  (%session-est-tokens sess))
         (is-trace? (and (pair? turns) (string-ci=? (car (car turns)) "trajectory_meta"))))
    (if is-trace?
      ;; Sequential state-trace adapter (maps trajectory steps -> generic L1/L2 Org sections)
      (let* ((meta   (cdr (car turns)))
             (env    (%parse-field meta "environment=" " | "))
             (outc   (%parse-field meta "outcome=" " | "))
             (goal   (let ((g (%parse-field meta "goal=" " | ")))
                       (if (fx> (string-length g) 0) g (ics-memory-bench-session-l1-abstract sess))))
             (steps  (filter (lambda (t)
                               (and (fx>= (string-length (car t)) 5)
                                    (string-ci=? (substring (car t) 0 5) "step_")))
                             turns))
             (prev-ls '())
             (secs '()))
        (let lp ((ss steps) (idx 0))
          (unless (null? ss)
            (let* ((raw  (cdr (car ss)))
                   (url  (%parse-field raw "URL=" " | "))
                   (act  (%parse-field raw "ACTION=" " | "))
                   (th   (%parse-field raw "THOUGHT=" " | "))
                   (ax   (%parse-field raw "AXTREE=" ""))
                   (ui0  (filter (lambda (ln) (fx>= (string-length ln) 3))
                                 (string-split ax #\newline)))
                   (ui   (map (lambda (ln) (ics-lmev2-compact-aria-line ln max-len: 120)) ui0)))
              (let-values (((app dis) (causal-state-diff-lists prev-ls ui)))
                (set! secs
                  (cons (make-ics-org-fold-section
                          sid idx
                          (if (fx> (string-length act) 0) act (string-append "step_" (number->string idx)))
                          (%extract-page-title ui url)
                          ui app dis th)
                        secs))
                (set! prev-ls ui)))
            (lp (cdr ss) (fx+ idx 1))))
        (let* ((outc-tag (if (fx> (string-length outc) 0)
                           (string-append "outcome_" (string-downcase outc))
                           #f))
               (eff-tags (if (and outc-tag (not (member outc-tag tags)))
                           (cons outc-tag tags)
                           tags)))
          (make-ics-org-fold-document
            sid
            (string-append "[" (if (fx> (string-length outc) 0) outc "trace") "] " goal)
            ts dstr ten
            (if (fx> (string-length env) 0) env "workspace")
            eff-tags
            (reverse secs)
            toks)))
      ;; General conversational / document / code / log adapter (100% lossless exact lines!)
      (let* ((secs
              (let lp ((xs turns) (idx 0) (acc '()))
                (if (null? xs)
                  (reverse acc)
                  (let* ((role (car (car xs)))
                         (txt  (cdr (car xs)))
                         (lns  (filter (lambda (ln) (fx> (string-length (string-trim ln)) 0))
                                       (string-split txt #\newline))))
                    (lp (cdr xs) (fx+ idx 1)
                        (cons (make-ics-org-fold-section
                                sid idx role dstr
                                (if (pair? lns) lns (list txt))
                                '() '() "")
                              acc)))))))
        (make-ics-org-fold-document
          sid
          (let ((ab (string-trim (ics-memory-bench-session-l1-abstract sess))))
            (if (fx> (string-length ab) 0) ab sid))
          ts dstr ten "episodic-stream" tags secs toks)))))
