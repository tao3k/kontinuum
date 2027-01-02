;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Executable ITF + Attack-Replay + Boundary + 8-Thread Concurrency Oracle
;;; binding `dev/proofs/quint/tile_catalog_config_domain_and_calibration_safety_spec.qnt`
;;; to REAL `profiles/config/tile-catalog.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json json->alist)
        (only-in :clan/poo/object .o .@ .call)
        :tao3k/kontinuum/profiles/config/tile-catalog)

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
                  (sr (itf-int (jref st "sramCeiling")))
                  (db (itf-int (jref st "driftBps")))
                  (un (jref st "unsafeConfig")))
              (itf-not-unsafe un "tile-catalog unsafeConfig")
              (unless (and (fx>= vc 0) (fx>= rj 0)
                           (fx>= sr 8192) (fx<= sr 65536) (fx= (fxmodulo sr 256) 0)
                           (fx>= db 10100) (fx<= db 30000))
                (error "ITF state violates tile-catalog invariants" st))))
          states)))))

(def (run-attack-doc! doc)
  (let ((steps (jlist (jref doc "steps"))))
    (for-each
      (lambda (step)
        (let* ((st (jref step "state"))
               (act (jstr step "action"))
               (un (jref st "unsafeConfig")))
          (when (or (eq? un #t)
                    (equal? act "buggy_admit_dotdot_traversal_unaligned_sram_or_unsealed_eval"))
            (let ((bad-path (.call TileCatalogProfile. .extend (.o catalog-bundle-dir: "../secret")))
                  (bad-sram (.call TileCatalogProfile. .extend (.o max-sram-ceiling-bytes: 8193)))
                  (bad-seal (.call TileCatalogProfile. .extend (.o require-bundle-digest-seal: #f))))
              (unless (raises? (lambda () (tile-catalog-proto->desc bad-path)))
                (error "attack succeeded: dotdot path traversal admitted"))
              (unless (raises? (lambda () (tile-catalog-proto->desc bad-sram)))
                (error "attack succeeded: unaligned sram ceiling admitted"))
              (unless (raises? (lambda () (tile-catalog-proto->desc bad-seal)))
                (error "attack succeeded: unsealed catalog admitted"))
              (emit-refute-probe! "backward-refute" "tile-catalog-config-domain-and-calibration-safety:attack:path-traversal-unaligned-sram-or-unsealed-catalog-bypass")
              (displayln "CONFORMANCE-ATTACK-REJECTED path-traversal-unaligned-sram-or-unsealed-catalog-bypass")
              (exit 1)))))
      steps)
    (displayln "CONFORMANCE-ATTACK-UNEXPECTED-ACCEPT")
    (exit 0)))

(def (check-boundary-probes!)
  ;; 1. Default profile & domain metadata
  (let* ((d0 (.call TileCatalogProfile. .to-desc))
         (j0 (.call TileCatalogProfile. .to-json)))
    (unless (and (tile-catalog-desc? d0)
                 (hash-table? j0)
                 (eq? (.@ TileCatalogConfigDomain. domain-id) 'tile-catalog)
                 (= (.@ TileCatalogConfigDomain. schema-version) 1)
                 (equal? (.@ TileCatalogConfigDomain. cold-slots)
                         '(target-platform-id max-sram-ceiling-bytes))
                 (= (length (.@ TileCatalogConfigDomain. slot-aliases)) 3)
                 (= (length (.@ TileCatalogConfigDomain. retired-slots)) 2))
      (error "default TileCatalogProfile or domain metadata mismatch")))

  ;; 2. Valid boundary configs (exact lower/upper bounds + exact integer -> flonum conversion + benign a..b path)
  (let* ((p-lo (.call TileCatalogProfile. .extend
                 (.o profile-id: 'tc-lo
                     target-platform-id: 'apple-m3-max
                     max-sram-ceiling-bytes: 8192
                     catalog-bundle-dir: "/var/cache/a..b/tiles"
                     coalesced-narrow-factor: 0.25
                     zero-shift-factor: 1
                     fp32-epilogue-factor: 4.0
                     drift-threshold-bps: 10100
                     auto-persist-cadence-promotions: #f)))
         (d-lo (tile-catalog-proto->desc p-lo))
         (p-hi (.call TileCatalogProfile. .extend
                 (.o max-sram-ceiling-bytes: 65536
                     catalog-bundle-dir: (make-string 512 #\a)
                     drift-threshold-bps: 30000)))
         (d-hi (tile-catalog-proto->desc p-hi)))
    (unless (and (= (tile-catalog-desc-max-sram-ceiling-bytes d-lo) 8192)
                 (flonum? (tile-catalog-desc-zero-shift-factor d-lo))
                 (= (tile-catalog-desc-zero-shift-factor d-lo) 1.0)
                 (= (tile-catalog-desc-drift-threshold-bps d-lo) 10100)
                 (not (tile-catalog-desc-auto-persist-cadence-promotions d-lo))
                 (= (tile-catalog-desc-max-sram-ceiling-bytes d-hi) 65536)
                 (= (tile-catalog-desc-drift-threshold-bps d-hi) 30000))
      (error "valid boundary tile-catalog descriptors mismatch")))

  ;; 3. All fail-closed negative boundary cases
  (for-each
    (lambda (overlay)
      (let ((p (.call TileCatalogProfile. .extend overlay)))
        (unless (raises? (lambda () (tile-catalog-proto->desc p)))
          (error "invalid tile-catalog overlay wrongly accepted"))))
    (list (.o profile-id: (string->symbol ""))
          (.o profile-id: 'bad/prof)
          (.o profile-id: (string->symbol (make-string 129 #\x)))
          (.o profile-id: "not-a-symbol")
          (.o target-platform-id: (string->symbol ""))
          (.o target-platform-id: (string->symbol "bad plat"))
          (.o target-platform-id: (string->symbol "bad\\plat"))
          (.o max-sram-ceiling-bytes: 8191)
          (.o max-sram-ceiling-bytes: 8193)
          (.o max-sram-ceiling-bytes: 65537)
          (.o max-sram-ceiling-bytes: 65792)
          (.o catalog-bundle-dir: "..")
          (.o catalog-bundle-dir: "../escape")
          (.o catalog-bundle-dir: "/safe/../escape")
          (.o catalog-bundle-dir: "/safe/..")
          (.o catalog-bundle-dir: "win\\path")
          (.o catalog-bundle-dir: (string #\a (integer->char 10) #\b))
          (.o catalog-bundle-dir: (string #\a (integer->char 127) #\b))
          (.o catalog-bundle-dir: (make-string 513 #\a))
          (.o coalesced-narrow-factor: 0.24)
          (.o coalesced-narrow-factor: 4.01)
          (.o coalesced-narrow-factor: +nan.0)
          (.o zero-shift-factor: +inf.0)
          (.o fp32-epilogue-factor: 0.0)
          (.o drift-threshold-bps: 10099)
          (.o drift-threshold-bps: 30001)
          (.o auto-persist-cadence-promotions: 'yes)
          (.o require-bundle-digest-seal: #f)
          (.o turn-pin-catalog-snapshot: #f)
          (.o zero-hot-path-eval: #f)))
  (emit-refute-probe! "boundary" "tile-catalog-config-domain-and-calibration-safety:sram-alignment-traversal-calibration-and-seals"))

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
                               (let ilp ((k 0))
                                 (when (fx< k 16)
                                   (let* ((sram (fx+ 8192 (fx* (fxmodulo (fx+ my-id k) 8) 4096)))
                                          (p (.call TileCatalogProfile. .extend
                                               (.o max-sram-ceiling-bytes: sram
                                                   drift-threshold-bps: (fx+ 11000 (fx* k 100)))))
                                          (d (tile-catalog-proto->desc p)))
                                     (unless (= (tile-catalog-desc-max-sram-ceiling-bytes d) sram)
                                       (error "concurrent sram mismatch" my-id sram))
                                     (unless (raises? (lambda ()
                                                        (validate-tile-catalog-proto!
                                                          (.call TileCatalogProfile. .extend
                                                            (.o catalog-bundle-dir: "/x/../y")))))
                                       (error "concurrent traversal bypass" my-id)))
                                   (ilp (fx+ k 1))))))))
                       acc)))))))
    (for-each thread-join! threads)
    (let lp ((i 0))
      (when (fx< i 8)
        (when (vector-ref errors i)
          (error "concurrent tile-catalog worker failed" i (vector-ref errors i)))
        (lp (fx+ i 1)))))
  (emit-refute-probe! "concurrency" "tile-catalog-config-domain-and-calibration-safety:concurrent-8thread-proto-validation-and-desc-storm"))

(def (main . args)
  (cond
   ((and (pair? args) (equal? (car args) "--attack-trace") (pair? (cdr args)))
    (run-attack-doc! (call-with-input-string (read-file-string (cadr args)) read-json)))
   ((and (pair? args) (equal? (car args) "--batch-traces") (pair? (cdr args)))
    (for-each replay-one-itf-trace! (cdr args))
    (check-boundary-probes!)
    (check-concurrency-probe!)
    (displayln "CONFORMANCE-OK"))
   (else
    (for-each replay-one-itf-trace! args)
    (check-boundary-probes!)
    (check-concurrency-probe!)
    (displayln "CONFORMANCE-OK"))))
