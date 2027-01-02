;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Executable ITF + Attack-Replay + Boundary + 8-Thread Concurrency Oracle
;;; binding `dev/proofs/quint/grammar_catalog_config_domain_safety_spec.qnt`
;;; to REAL `profiles/config/grammar-catalog.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json json->alist)
        (only-in :clan/poo/object .o .@ .call)
        :tao3k/kontinuum/profiles/config/grammar-catalog)

(include "itf-harness.ss")

(def (itf-int x) (jint x))
(def (jstr st key) (let ((v (jref st key))) (if (string? v) v "")))
(def (itf-not-unsafe v msg) (when (eq? v #t) (error msg)))

(def (raises? thunk)
  (with-catch (lambda (_e) #t) (lambda () (thunk) #f)))

(def (replay-one-itf-trace! path)
  (let* ((doc (call-with-input-string (read-file-string path) read-json)))
    (if (equal? (jstr doc "schema") "leanpoo.attack-trace.v1")
      (run-attack-doc! doc)
      (let ((states (jlist (jref doc "states"))))
        (when (or (not (list? states)) (null? states))
          (error "ITF trace missing states" path))
        (for-each
          (lambda (st)
            (let ((vc (itf-int (jref st "validatedCount")))
                  (rj (itf-int (jref st "rejectedCount")))
                  (lr (itf-int (jref st "maxLrStates")))
                  (pr (itf-int (jref st "maxProductions")))
                  (un (jref st "unsafeCatalog")))
              (itf-not-unsafe un "grammar-catalog unsafeCatalog")
              (unless (and (fx>= vc 0) (fx>= rj 0)
                           (fx>= lr 16) (fx<= lr 4096)
                           (fx>= pr 8) (fx<= pr 2048))
                (error "ITF state violates grammar-catalog invariants" st))))
          states)))))

(def (run-attack-doc! doc)
  (let ((steps (jlist (jref doc "steps"))))
    (for-each
      (lambda (step)
        (let* ((st (jref step "state"))
               (act (jstr step "action"))
               (un (jref st "unsafeCatalog")))
          (when (or (eq? un #t)
                    (equal? act "buggy_admit_traversal_profile_id_or_unverified_r1_firewall"))
            (let ((bad-prof (.call GrammarCatalogProfile. .extend (.o profile-id: (string->symbol "bad..prof"))))
                  (bad-r1   (.call GrammarCatalogProfile. .extend (.o require-spec-complete-for-r1-hard: #f)))
                  (bad-ipc  (.call GrammarCatalogProfile. .extend (.o zero-hot-path-ipc: #f))))
              (unless (raises? (lambda () (grammar-catalog-proto->desc bad-prof)))
                (error "attack succeeded: traversal profile-id admitted"))
              (unless (raises? (lambda () (grammar-catalog-proto->desc bad-r1)))
                (error "attack succeeded: unverified R1-hard promotion admitted"))
              (unless (raises? (lambda () (grammar-catalog-proto->desc bad-ipc)))
                (error "attack succeeded: hot-path IPC enabled"))
              (emit-refute-probe! "backward-refute" "grammar-catalog-config-domain-safety:attack:traversal-profile-id-or-unverified-r1-promotion-bypass")
              (displayln "CONFORMANCE-ATTACK-REJECTED traversal-profile-id-or-unverified-r1-promotion-bypass")
              (exit 1)))))
      steps)
    (displayln "CONFORMANCE-ATTACK-UNEXPECTED-ACCEPT")
    (exit 0)))

(def (make-n-grammars n)
  (let lp ((i 0) (acc '()))
    (if (fx>= i n)
      (reverse acc)
      (lp (fx+ i 1)
          (cons (string->symbol (string-append "g-" (number->string i))) acc)))))

(def (check-boundary-probes!)
  ;; 1. Default profile & domain metadata
  (let* ((d0 (.call GrammarCatalogProfile. .to-desc))
         (j0 (.call GrammarCatalogProfile. .to-json))
         (aliases (.@ GrammarCatalogConfigDomain. slot-aliases))
         (en-conv (cddr (assq 'enabled-grammars aliases))))
    (unless (and (grammar-catalog-desc? d0)
                 (hash-table? j0)
                 (eq? (.@ GrammarCatalogConfigDomain. domain-id) 'grammars)
                 (fx= (.@ GrammarCatalogConfigDomain. schema-version) 1)
                 (equal? (.@ GrammarCatalogConfigDomain. cold-slots)
                         '(max-lr-states max-productions))
                 (fx= (length aliases) 3)
                 (fx= (length (.@ GrammarCatalogConfigDomain. retired-slots)) 2)
                 (equal? (en-conv '("json-object")) '("json-object"))
                 (equal? (en-conv "json-object") '("json-object"))
                 (eq? (en-conv 42) 42))
      (error "default GrammarCatalogProfile or domain metadata mismatch")))

  ;; 2. Valid exact lower & upper boundaries (incl. 64 active grammars & 96-char ID)
  (let* ((g64 (make-n-grammars 64))
         (id96 (string->symbol (make-string 96 #\a)))
         (p-lo (.call GrammarCatalogProfile. .extend
                 (.o profile-id: 'G0_a-b.c
                     default-grammar-id: id96
                     active-grammar-ids: (list id96)
                     max-lr-states: 16
                     max-productions: 8
                     max-compile-ms: 1
                     min-seen-for-auto-synthesis: 2
                     cached-lr-step-max-us: 1
                     allow-meta-grammar-synthesis: #f)))
         (d-lo (grammar-catalog-proto->desc p-lo))
         (p-hi (.call GrammarCatalogProfile. .extend
                 (.o default-grammar-id: (car g64)
                     active-grammar-ids: g64
                     max-lr-states: 4096
                     max-productions: 2048
                     max-compile-ms: 50
                     min-seen-for-auto-synthesis: 64
                     cached-lr-step-max-us: 50
                     allow-meta-grammar-synthesis: #t)))
         (d-hi (grammar-catalog-proto->desc p-hi)))
    (unless (and (fx= (grammar-catalog-desc-max-lr-states d-lo) 16)
                 (fx= (grammar-catalog-desc-max-productions d-lo) 8)
                 (fx= (grammar-catalog-desc-max-compile-ms d-lo) 1)
                 (fx= (grammar-catalog-desc-min-seen-for-auto-synthesis d-lo) 2)
                 (fx= (grammar-catalog-desc-cached-lr-step-max-us d-lo) 1)
                 (not (grammar-catalog-desc-allow-meta-grammar-synthesis d-lo))
                 (fx= (grammar-catalog-desc-max-lr-states d-hi) 4096)
                 (fx= (grammar-catalog-desc-max-productions d-hi) 2048)
                 (fx= (grammar-catalog-desc-max-compile-ms d-hi) 50)
                 (fx= (grammar-catalog-desc-min-seen-for-auto-synthesis d-hi) 64)
                 (fx= (grammar-catalog-desc-cached-lr-step-max-us d-hi) 50))
      (error "valid boundary grammar-catalog descriptors mismatch")))

  ;; 3. All negative fail-closed boundaries
  (unless (raises? (lambda () (validate-grammar-catalog-proto! "not-an-object")))
    (error "non-object prototype accepted"))
  (let ((g65 (make-n-grammars 65)))
    (for-each
      (lambda (overlay)
        (let ((p (.call GrammarCatalogProfile. .extend overlay)))
          (unless (raises? (lambda () (grammar-catalog-proto->desc p)))
            (error "invalid grammar-catalog overlay wrongly accepted"))))
      (list (.o profile-id: (string->symbol ""))
            (.o profile-id: (string->symbol "-bad-lead"))
            (.o profile-id: (string->symbol "bad..dotdot"))
            (.o profile-id: (string->symbol "bad/slash"))
            (.o profile-id: (string->symbol "bad space"))
            (.o profile-id: (string->symbol (make-string 97 #\a)))
            (.o profile-id: "not-a-symbol")
            (.o default-grammar-id: (string->symbol ""))
            (.o default-grammar-id: (string->symbol "bad..id"))
            (.o default-grammar-id: 'not-in-active)
            (.o active-grammar-ids: '())
            (.o active-grammar-ids: g65)
            (.o active-grammar-ids: '(json-object json-object))
            (.o active-grammar-ids: (list 'json-object (string->symbol "bad/g")))
            (.o max-lr-states: 15)
            (.o max-lr-states: 4097)
            (.o max-productions: 7)
            (.o max-productions: 2049)
            (.o max-compile-ms: 0)
            (.o max-compile-ms: 51)
            (.o min-seen-for-auto-synthesis: 1)
            (.o min-seen-for-auto-synthesis: 65)
            (.o cached-lr-step-max-us: 0)
            (.o cached-lr-step-max-us: 51)
            (.o allow-meta-grammar-synthesis: 'yes)
            (.o require-spec-complete-for-r1-hard: #f)
            (.o require-bpe-roundtrip-for-r1-hard: #f)
            (.o turn-pin-grammar-snapshot: #f)
            (.o zero-hot-path-ipc: #f))))

  (emit-refute-probe! "boundary" "grammar-catalog-config-domain-safety:canonical-ids-lr-ceilings-and-r1-firewall"))

(def (check-concurrency-probe!)
  (let* ((errors (make-vector 8 #f))
         (threads
           (let lp ((tid 0) (acc '()))
             (if (fx>= tid 8)
               (reverse acc)
               (let ((my-id tid))
                 (lp (fx+ tid 1)
                     (cons
                       (spawn
                         (lambda ()
                           (with-catch
                             (lambda (e) (vector-set! errors my-id e))
                             (lambda ()
                               (let loop ((k 0))
                                 (when (fx< k 30)
                                   (let* ((lr (fx+ 16 (fx* (fxmodulo (fx+ my-id k) 64) 64)))
                                          (pr (fx+ 8 (fx* (fxmodulo (fx+ my-id k) 32) 64)))
                                          (p (.call GrammarCatalogProfile. .extend
                                               (.o max-lr-states: lr max-productions: pr)))
                                          (d (grammar-catalog-proto->desc p)))
                                     (unless (and (fx= (grammar-catalog-desc-max-lr-states d) lr)
                                                  (fx= (grammar-catalog-desc-max-productions d) pr))
                                       (error "concurrent grammar-catalog desc mismatch"))
                                     (unless (raises? (lambda ()
                                                        (grammar-catalog-proto->desc
                                                          (.call GrammarCatalogProfile. .extend
                                                            (.o profile-id: (string->symbol "bad..p"))))))
                                       (error "concurrent traversal profile-id admitted")))
                                   (loop (fx+ k 1))))))))
                       acc)))))))
    (for-each thread-join! threads)
    (let lp ((i 0))
      (when (fx< i 8)
        (let ((e (vector-ref errors i)))
          (when e (raise e)))
        (lp (fx+ i 1)))))
  (emit-refute-probe! "concurrency" "grammar-catalog-config-domain-safety:concurrent-8thread-catalog-validation-and-desc-storm"))

(def (main . args)
  (cond
    ((and (pair? args) (equal? (car args) "--attack-trace") (pair? (cdr args)))
     (run-attack-doc! (call-with-input-string (read-file-string (cadr args)) read-json)))
    ((and (pair? args) (equal? (car args) "--batch-traces"))
     (for-each replay-one-itf-trace! (cdr args))
     (check-boundary-probes!)
     (check-concurrency-probe!)
     (displayln "CONFORMANCE-OK grammar-catalog-config-domain-safety"))
    ((pair? args)
     (replay-one-itf-trace! (car args))
     (check-boundary-probes!)
     (check-concurrency-probe!)
     (displayln "CONFORMANCE-OK grammar-catalog-config-domain-safety"))
    (else
     (check-boundary-probes!)
     (check-concurrency-probe!)
     (displayln "CONFORMANCE-OK grammar-catalog-config-domain-safety"))))
