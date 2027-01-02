;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/server/http-plane/features/delimited-gateway/session-timeline-dag
;;; Feature:   Pure immutable Session Timeline DAG algebra, field-bound FNV-1a
;;;            Continuation Cut construction & tamper-proof seal verification,
;;;            strictly descending contiguous turn-index & unique-branch
;;;            validators, optimistic head-signature CAS helpers, LCA, and
;;;            branch telemetry.
;;;
;;; Strictly ZERO direct C/FFI imports, ZERO mutexes, ZERO side effects.

(import (only-in :tao3k/kontinuum/std/ops/byte-codec-ops fnv32-string)
        (only-in :tao3k/kontinuum/server/http-plane/features/delimited-gateway/checkpoint
                 continuation-cut-fnv1a-seal))

(export
  timeline-string-seal
  timeline-envelope-seal
  timeline-entry-proof-cert
  timeline-make-cut-entry
  timeline-cut-fields-bound?
  timeline-verify-cut-seal
  timeline-entry-seal-valid?
  timeline-make-branch-rec
  timeline-dag-active-branch
  timeline-dag-branches
  timeline-dag-get-branch
  timeline-dag-put-branch
  timeline-empty-dag
  timeline-slice-entries-to-turn
  timeline-entries-contiguous?
  timeline-branches-unique?
  timeline-valid-branch-kv?
  timeline-dag-valid?
  timeline-branch-head-signature
  timeline-head-signature-matches?
  timeline-compute-lca-turn
  timeline-branch-telemetry)

(def (timeline-string-seal s)
  (fnv32-string s))

(def (timeline-envelope-seal payload)
  (timeline-string-seal (with-output-to-string (lambda () (write payload)))))

(def (timeline-entry-proof-cert entry)
  (let ((pc (and (list? entry) (assq 'proof-cert entry))))
    (if (and pc (string? (cdr pc))) (cdr pc) "")))

(def (timeline-make-cut-entry turn-idx slot model-id cursor-tok ntoks ple-lookups seed (proof-cert ""))
  (let* ((cert   (if (string? proof-cert) proof-cert ""))
         (cert-h (if (> (string-length cert) 0) (timeline-string-seal cert) 0))
         (fields (list 1 slot cursor-tok ntoks turn-idx ple-lookups cert-h seed))
         (seal   (continuation-cut-fnv1a-seal fields)))
    (append
      `((turn-idx    . ,turn-idx)
        (slot        . ,slot)
        (model-id    . ,model-id)
        (cursor-tok  . ,cursor-tok)
        (tokens      . ,ntoks)
        (ple-lookups . ,ple-lookups)
        (seed        . ,seed)
        (fields      . ,fields)
        (seal        . ,seal))
      (if (> (string-length cert) 0) `((proof-cert . ,cert)) '()))))

;; Binds all eight sealed tuple entries `(1 slot cursor-tok tokens turn-idx ple-lookups cert-h seed)`
;; directly against the top-level alist fields so mutating any alist value fails closed.
(def (timeline-cut-fields-bound? entry)
  (and (list? entry)
       (let ((p-turn  (assq 'turn-idx entry))
             (p-slot  (assq 'slot entry))
             (p-mid   (assq 'model-id entry))
             (p-cur   (assq 'cursor-tok entry))
             (p-toks  (assq 'tokens entry))
             (p-ple   (assq 'ple-lookups entry))
             (p-seed  (assq 'seed entry))
             (p-flds  (assq 'fields entry))
             (p-seal  (assq 'seal entry))
             (p-cert  (assq 'proof-cert entry)))
         (and (pair? p-turn) (pair? p-slot) (pair? p-mid) (pair? p-cur)
              (pair? p-toks) (pair? p-ple) (pair? p-seed)
              (pair? p-flds) (pair? p-seal)
              (string? (cdr p-mid))
              (exact-integer? (cdr p-turn))
              (> (cdr p-turn) 0)
              (exact-integer? (cdr p-slot))
              (exact-integer? (cdr p-cur))
              (exact-integer? (cdr p-toks))
              (>= (cdr p-toks) 0)
              (exact-integer? (cdr p-ple))
              (>= (cdr p-ple) 0)
              (exact-integer? (cdr p-seed))
              (exact-integer? (cdr p-seal))
              (or (not p-cert) (string? (cdr p-cert)))
              (let ((fields (cdr p-flds)))
                (and (list? fields)
                     (= (length fields) 8)
                     (let* ((cert   (if (and p-cert (string? (cdr p-cert))) (cdr p-cert) ""))
                            (exp-ch (if (> (string-length cert) 0)
                                      (timeline-string-seal cert)
                                      0)))
                       (and (exact-integer? (list-ref fields 0))
                            (= (list-ref fields 0) 1)
                            (exact-integer? (list-ref fields 1))
                            (= (list-ref fields 1) (cdr p-slot))
                            (exact-integer? (list-ref fields 2))
                            (= (list-ref fields 2) (cdr p-cur))
                            (exact-integer? (list-ref fields 3))
                            (= (list-ref fields 3) (cdr p-toks))
                            (exact-integer? (list-ref fields 4))
                            (= (list-ref fields 4) (cdr p-turn))
                            (exact-integer? (list-ref fields 5))
                            (= (list-ref fields 5) (cdr p-ple))
                            (exact-integer? (list-ref fields 6))
                            (= (list-ref fields 6) exp-ch)
                            (exact-integer? (list-ref fields 7))
                            (= (list-ref fields 7) (cdr p-seed))))))))))

(def (timeline-verify-cut-seal entry)
  (and (timeline-cut-fields-bound? entry)
       (let* ((fields (cdr (assq 'fields entry)))
              (stored (cdr (assq 'seal entry)))
              (calc   (continuation-cut-fnv1a-seal fields)))
         (= stored calc))))

(def (timeline-entry-seal-valid? entry)
  (timeline-verify-cut-seal entry))

(def (timeline-make-branch-rec parent fork-turn entries)
  `((parent    . ,parent)
    (fork-turn . ,fork-turn)
    (entries   . ,entries)))

(def (timeline-dag-active-branch dag)
  (let ((p (and (list? dag) (assq 'active-branch dag))))
    (and p (cdr p))))

(def (timeline-dag-branches dag)
  (let ((p (and (list? dag) (assq 'branches dag))))
    (if (and p (list? (cdr p))) (cdr p) '())))

(def (timeline-dag-get-branch dag bname)
  (let ((p (assoc bname (timeline-dag-branches dag))))
    (and p (cdr p))))

(def (timeline-dag-put-branch dag bname brec new-active)
  (let* ((bs (timeline-dag-branches dag))
         (filtered (let lp ((xs bs) (acc '()))
                     (cond ((null? xs) (reverse acc))
                           ((equal? (caar xs) bname) (lp (cdr xs) acc))
                           (else (lp (cdr xs) (cons (car xs) acc))))))
         (updated (cons (cons bname brec) filtered)))
    `((active-branch . ,new-active)
      (branches      . ,updated))))

(def (timeline-empty-dag)
  `((active-branch . "main")
    (branches      . (("main" . ,(timeline-make-branch-rec "" 0 '()))))))

(def (timeline-slice-entries-to-turn entries target-turn)
  (let lp ((xs entries))
    (if (or (null? xs) (<= (cdr (assq 'turn-idx (car xs))) target-turn))
      xs
      (lp (cdr xs)))))

;; Strictly descending contiguous turn indices: n, n-1, ..., 1 with every cut
;; passing full field-bound FNV-1a seal verification.
(def (timeline-entries-contiguous? entries)
  (and (pair? entries)
       (list? entries)
       (let lp ((xs entries) (expected (length entries)))
         (cond
          ((null? xs) (= expected 0))
          (else
           (let ((e (car xs)))
             (and (timeline-verify-cut-seal e)
                  (= (cdr (assq 'turn-idx e)) expected)
                  (lp (cdr xs) (- expected 1)))))))))

(def (timeline-branches-unique? bs)
  (and (pair? bs)
       (list? bs)
       (let lp ((xs bs) (seen '()))
         (cond
          ((null? xs) #t)
          ((not (pair? (car xs))) #f)
          (else
           (let ((nm (caar xs)))
             (and (string? nm)
                  (> (string-length nm) 0)
                  (not (member nm seen))
                  (lp (cdr xs) (cons nm seen)))))))))

(def (timeline-valid-branch-kv? kv)
  (and (pair? kv)
       (string? (car kv))
       (> (string-length (car kv)) 0)
       (list? (cdr kv))
       (pair? (assq 'parent (cdr kv)))
       (string? (cdr (assq 'parent (cdr kv))))
       (pair? (assq 'fork-turn (cdr kv)))
       (exact-integer? (cdr (assq 'fork-turn (cdr kv))))
       (>= (cdr (assq 'fork-turn (cdr kv))) 0)
       (pair? (assq 'entries (cdr kv)))
       (timeline-entries-contiguous? (cdr (assq 'entries (cdr kv))))))

(def (timeline-dag-valid? dag)
  (let ((act (timeline-dag-active-branch dag))
        (bs  (timeline-dag-branches dag)))
    (and (string? act)
         (> (string-length act) 0)
         (timeline-branches-unique? bs)
         (and (timeline-dag-get-branch dag act) #t)
         (andmap timeline-valid-branch-kv? bs))))

;; Optimistic CAS head signature for a branch: `(turn-count . head-seal-or-zero)`.
(def (timeline-branch-head-signature brec)
  (let* ((ents (if (and (list? brec) (pair? (assq 'entries brec)))
                 (cdr (assq 'entries brec))
                 '()))
         (len  (length ents))
         (head (and (pair? ents) (car ents)))
         (seal (if (and head (pair? (assq 'seal head)))
                 (cdr (assq 'seal head))
                 0)))
    (cons len seal)))

(def (timeline-head-signature-matches? expected-sig cur-brec)
  (let ((cur-sig (timeline-branch-head-signature cur-brec)))
    (and (pair? expected-sig)
         (= (car expected-sig) (car cur-sig))
         (= (cdr expected-sig) (cdr cur-sig)))))

;; Cryptographic Lowest Common Ancestor turn: walks chronological prefixes
;; while turn-idx and FNV-1a Continuation Cut seal match identically.
(def (timeline-compute-lca-turn entries-a entries-b)
  (let lp ((as (reverse entries-a)) (bs (reverse entries-b)) (lca 0))
    (if (or (null? as) (null? bs))
      lca
      (let ((a (car as)) (b (car bs)))
        (if (and (= (cdr (assq 'turn-idx a)) (cdr (assq 'turn-idx b)))
                 (= (cdr (assq 'seal a)) (cdr (assq 'seal b))))
          (lp (cdr as) (cdr bs) (cdr (assq 'turn-idx a)))
          lca)))))

(def (timeline-branch-telemetry entries)
  (let lp ((xs entries) (toks 0) (ple 0))
    (if (null? xs)
      (let* ((head (and (pair? entries) (car entries)))
             (cnt  (length entries))
             (sc   (+ toks (* 2 ple) (* 10 cnt))))
        `((turns         . ,cnt)
          (total-tokens  . ,toks)
          (total-ple     . ,ple)
          (score         . ,sc)
          (latest-model  . ,(if head (cdr (assq 'model-id head)) ""))
          (latest-cursor . ,(if head (cdr (assq 'cursor-tok head)) 0))
          (latest-seal   . ,(if head (cdr (assq 'seal head)) 0))))
      (lp (cdr xs)
          (+ toks (cdr (assq 'tokens (car xs))))
          (+ ple  (cdr (assq 'ple-lookups (car xs))))))))
