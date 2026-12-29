;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/swa-envelope-policy
;;;
;;; Boundary L0: Single-Source-of-Truth (`SSOT`) `SwaEnvelopePolicy.` POO Object,
;;; Structural Symbol-Dense BPE Calibration (`Theorem 163a-b`), Section-Stratified
;;; Shannon Topic Signatures (`Theorem 161`), and Structural Outcome Polarity.

(import (only-in :clan/poo/object .def)
        (only-in :std/list/list filter)
        (only-in :tao3k/kontinuum/compiler/stratum-graph-kv/core c4-stable-sort)
        (only-in :tao3k/kontinuum/reasoning/temporal-causality/epistemic-multilingual-structural-atoms
                 epistemic-estimate-calibrated-bpe-tokens))

(export
  SwaEnvelopePolicy.
  doc-outcome-polarity
  doc-outcome-label
  compute-doc-shannon-topic-atoms
  epistemic-estimate-symbol-dense-bpe
  epistemic-compute-swa-dual-turn-budgets
  epistemic-swa-calibrate-bpe-budget)

(declare (block) (standard-bindings) (extended-bindings))

(.def SwaEnvelopePolicy.
  feature-name:                'swa-envelope-policy-ssot
  default-swa-slack:           1536
  default-ctx-budget:          2800
  default-l0-cap-bpe:          620
  default-stratum2-cap-bpe:    1350
  default-unfold-wave-bpe:     520
  max-abductive-unfold-waves:  3
  adaptive-thinking-fast-toks: 0
  adaptive-thinking-deep-toks: 256
  zero-nl-phrase-hardcoding?:  #t
  zero-regex?:                 #t)

(def (%ci-sub? (hay : :string) (needle : :string)) => :boolean
  (let* ((h (string-downcase hay)) (n (string-downcase needle))
         (hl (string-length h)) (nl (string-length n)))
    (if (fx= nl 0)
      #t
      (let lp ((i 0))
        (cond ((fx> (fx+ i nl) hl) #f)
              ((string=? (substring h i (fx+ i nl)) n) #t)
              (else (lp (fx+ i 1))))))))

;;; Domain-agnostic structural outcome polarity read strictly from document tags.
(def (doc-outcome-polarity (tags : :list))
  (let lp ((ts tags))
    (cond
      ((null? ts) #f)
      ((and (string? (car ts))
            (or (%ci-sub? (car ts) "failure")
                (%ci-sub? (car ts) "failed")
                (%ci-sub? (car ts) "gotcha")))
       'negative)
      ((and (string? (car ts))
            (or (%ci-sub? (car ts) "success")
                (%ci-sub? (car ts) "resolved")))
       'positive)
      (else (lp (cdr ts))))))

(def (doc-outcome-label (tags : :list)) => :string
  (let ((pol (doc-outcome-polarity tags)))
    (cond ((eq? pol 'negative) "OUTCOME:failure")
          ((eq? pol 'positive) "OUTCOME:success")
          (else ""))))

(def (%strip-trail-punct (s : :string)) => :string
  (let lp ((end (string-length s)))
    (if (fx<= end 0)
      ""
      (let ((c (string-ref s (fx- end 1))))
        (if (or (char=? c #\.) (char=? c #\,) (char=? c #\;)
                (char=? c #\:) (char=? c #\!) (char=? c #\?))
          (lp (fx- end 1))
          (substring s 0 end))))))

;;; Query-Invariant Section-Stratified Shannon-IDF Topic Signature Extractor (`Theorem 161`).
(def (compute-doc-shannon-topic-atoms
       (doc-sec-keys : :list)
       (saht : :t)
       (doc-dfht : :t)
       (n-docs : :fixnum)
       max-atoms: (k : :fixnum := 6)) => :list
  (if (or (null? doc-sec-keys) (fx<= k 0))
    '()
    (let* ((per-sec
            (map (lambda (sk)
                   (let ((seen-s (make-hash-table)) (acc '()) (ord 0))
                     (for-each
                       (lambda (raw-a)
                         (let ((a (%strip-trail-punct raw-a)))
                           (when (and (fx>= (string-length a) 4) (not (hash-key? seen-s a)))
                             (hash-put! seen-s a #t)
                             (let* ((ddf (max 1 (hash-ref doc-dfht raw-a (hash-ref doc-dfht a 1))))
                                    (wt  (fxquotient (fx* (max 1 n-docs) 1000) (fx+ ddf 1))))
                               (when (or (fx< n-docs 4) (fx<= (fx* ddf 3) (fx* n-docs 2)))
                                 (set! acc (cons (list a wt ord) acc))
                                 (set! ord (fx+ ord 1)))))))
                       (hash-ref saht sk '()))
                     (c4-stable-sort
                       acc
                       (lambda (x y)
                         (if (fx= (cadr x) (cadr y))
                           (fx< (caddr x) (caddr y))
                           (fx> (cadr x) (cadr y)))))))
                 doc-sec-keys))
           (chosen '())
           (used   (make-hash-table)))
      (let round ((queues (filter pair? per-sec)))
        (when (and (fx< (length chosen) k) (pair? queues))
          (let ((next-q '()))
            (for-each
              (lambda (q)
                (let pop ((r q))
                  (cond
                    ((or (null? r) (fx>= (length chosen) k)) (void))
                    ((hash-key? used (caar r)) (pop (cdr r)))
                    (else
                     (hash-put! used (caar r) #t)
                     (set! chosen (cons (caar r) chosen))
                     (when (pair? (cdr r))
                       (set! next-q (cons (cdr r) next-q)))))))
              queues)
            (round (reverse next-q)))))
      (reverse chosen))))

;;; Language-agnostic structural SentencePiece upper-bound estimator (`Theorem 163a`).
(def (epistemic-estimate-symbol-dense-bpe (txt : :string)) => :fixnum
  (let* ((n   (string-length txt))
         (cal (epistemic-estimate-calibrated-bpe-tokens txt)))
    (if (fx= n 0)
      0
      (let lp ((i 0) (run 0) (toks 0))
        (if (fx>= i n)
          (max cal (fx+ toks (if (fx> run 0) (fxquotient (fx+ run 3) 4) 0)))
          (let* ((ch (string-ref txt i))
                 (cp (char->integer ch)))
            (cond
              ((or (and (fx>= cp 48) (fx<= cp 57))
                   (and (fx>= cp 65) (fx<= cp 90))
                   (and (fx>= cp 97) (fx<= cp 122)))
               (lp (fx+ i 1) (fx+ run 1) toks))
              ((fx> cp 127)
               (let ((fl (if (fx> run 0) (fxquotient (fx+ run 3) 4) 0)))
                 (lp (fx+ i 1) 0 (fx+ toks fl 1))))
              ((or (char=? ch #\space) (char=? ch #\newline)
                   (char=? ch #\tab)   (char=? ch #\return))
               (let ((fl (if (fx> run 0) (fxquotient (fx+ run 3) 4) 0)))
                 (lp (fx+ i 1) 0 (fx+ toks fl))))
              (else
               (let ((fl (if (fx> run 0) (fxquotient (fx+ run 3) 4) 0)))
                 (lp (fx+ i 1) 0 (fx+ toks fl 1)))))))))))

;;; Theorem 163a-b Dual-Turn SWA Prefix Rewind Budget Controller.
(def (epistemic-compute-swa-dual-turn-budgets
       (s2-req : :fixnum)
       swa-slack:    (swa-slack : :fixnum := 1536)
       gen-headroom: (g-max : :fixnum := 220)
       query-cap:    (q-cap : :fixnum := 140)
       unfold-cap:   (u-cap : :fixnum := 320)
       s2-floor:     (s2-fl : :fixnum := 700)
       l1-cap:       (l1-c  : :fixnum := 140))
  (let* ((headroom (max 0 (fx- swa-slack (fx+ g-max (fx+ q-cap u-cap)))))
         (s2-cap   (min s2-req (max s2-fl headroom)))
         (l1-bud   (min l1-c (fxquotient (fx* s2-cap 18) 100)))
         (l2-bud   (max 460 (fx- s2-cap l1-bud)))
         (u-rem    (min u-cap (max 64 (fx- swa-slack (fx+ s2-cap (fx+ q-cap g-max)))))))
    (values s2-cap l1-bud l2-bud u-rem)))

;;; Scales a real-token SWA cap into calibrated-BPE units using observed symbol density.
(def (epistemic-swa-calibrate-bpe-budget
       (real-cap : :fixnum)
       (sample-texts : :list)) => :fixnum
  (let lp ((xs sample-texts) (cal-sum 0) (den-sum 0))
    (if (null? xs)
      (let* ((ratio-pct (if (fx> cal-sum 0)
                          (min 185 (max 100 (fxquotient (fx* den-sum 100) cal-sum)))
                          100)))
        (max 420 (fxquotient (fx* real-cap 100) ratio-pct)))
      (let ((s (car xs)))
        (if (and (string? s) (fx> (string-length s) 0))
          (lp (cdr xs)
              (fx+ cal-sum (epistemic-estimate-calibrated-bpe-tokens s))
              (fx+ den-sum (epistemic-estimate-symbol-dense-bpe s)))
          (lp (cdr xs) cal-sum den-sum))))))
