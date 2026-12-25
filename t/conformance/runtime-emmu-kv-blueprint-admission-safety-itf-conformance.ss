;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `runtime/emmu-kv/blueprint-residency-admission.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/runtime/emmu-kv/blueprint-residency-admission)

(include "conformance-funflow-runner.ss")

(.def (RuntimeEmmuKvBlueprintAdmissionSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "runtime-emmu-kv-blueprint-admission-safety"
  source-path:          "runtime/emmu-kv/blueprint-residency-admission.ss"
  boundary-probe-id:    "runtime-emmu-kv-blueprint-admission-safety:bounds"
  concurrency-probe-id: "runtime-emmu-kv-blueprint-admission-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. Budget validity & default constructor bounds
    (let ((b-def (make-default-emmu-tier-budget))
          (b-ok  (make-emmu-tier-budget 8192 4096 2048 1024))
          (b-nh  (make-emmu-tier-budget -1 4096 2048 1024))
          (b-nw  (make-emmu-tier-budget 8192 -1 2048 1024))
          (b-nc  (make-emmu-tier-budget 8192 4096 -1 1024))
          (b-np  (make-emmu-tier-budget 8192 4096 2048 -1)))
      (cf-assert-true!  "budget-def-valid" (emmu-tier-budget-valid? b-def))
      (cf-assert-true!  "budget-ok-valid"  (emmu-tier-budget-valid? b-ok))
      (cf-assert-false! "budget-non-struct"(emmu-tier-budget-valid? #f))
      (cf-assert-false! "budget-neg-hot"   (emmu-tier-budget-valid? b-nh))
      (cf-assert-false! "budget-neg-warm"  (emmu-tier-budget-valid? b-nw))
      (cf-assert-false! "budget-neg-cold"  (emmu-tier-budget-valid? b-nc))
      (cf-assert-false! "budget-neg-pack"  (emmu-tier-budget-valid? b-np))
      (cf-assert-true!  "def-neg-mib-err"  (cf-rejects-error? (lambda () (make-default-emmu-tier-budget -1 1 1 1))))
      (cf-assert-true!  "def-huge-mib-err" (cf-rejects-error? (lambda () (make-default-emmu-tier-budget 2000000 1 1 1))))

      ;; 2. O(1) migration-effect whitelist
      (for-each (lambda (e) (cf-assert-true! "eff-valid" (emmu-migration-effect-valid? e)))
                +emmu-allowed-migration-effects+)
      (cf-assert-false! "eff-unknown" (emmu-migration-effect-valid? 'emmu/silent-copy))
      (cf-assert-false! "eff-non-sym" (emmu-migration-effect-valid? "no-migration-needed"))

      ;; 3. Admitted plans via direct function and EmmuBlueprintAdmissionIface
      (let* ((iface (make-emmu-blueprint-admission-iface b-ok))
             (st0   (EmmuBlueprintAdmissionIface-stats iface))
             (m0    (cdr (assq 'migrations-scheduled st0)))
             (al-ok '((hot-gpu . 4096) (warm-uma . 2048) (cold-bitplane . 1024) (packstore . 512) (total . 7680)))
             (r0    (EmmuBlueprintAdmissionIface-admit-plan iface al-ok '()))
             (r1    (EmmuBlueprintAdmissionIface-admit-plan iface al-ok '(emmu/zero-copy-uma-map emmu/async-mmap-page-in)))
             (st1   (EmmuBlueprintAdmissionIface-stats iface))
             (m1    (cdr (assq 'migrations-scheduled st1))))
        (cf-assert-true! "iface-pred"     (EmmuBlueprintAdmissionIface? iface))
        (cf-assert-true! "r0-admitted"    (emmu-blueprint-admission-receipt-admitted? r0))
        (cf-assert-eq!   "r0-reason"      (emmu-blueprint-admission-receipt-reason r0) 'admitted)
        (cf-assert-eq!   "r0-hot-hr"      (emmu-blueprint-admission-receipt-hot-gpu-headroom r0) 4096)
        (cf-assert-eq!   "r0-warm-hr"     (emmu-blueprint-admission-receipt-warm-uma-headroom r0) 2048)
        (cf-assert-eq!   "r0-cold-hr"     (emmu-blueprint-admission-receipt-cold-bitplane-headroom r0) 1024)
        (cf-assert-eq!   "r0-pack-hr"     (emmu-blueprint-admission-receipt-packstore-headroom r0) 512)
        (cf-assert-eq!   "r0-migs"        (emmu-blueprint-admission-receipt-explicit-migrations r0) 0)
        (cf-assert-true! "r1-admitted"    (emmu-blueprint-admission-receipt-admitted? r1))
        (cf-assert-eq!   "r1-migs"        (emmu-blueprint-admission-receipt-explicit-migrations r1) 2)
        (cf-assert-eq!   "stats-mig-inc"  (fx- m1 m0) 2))

      ;; 4. Fail-closed rejections across all 9 error reasons
      (let ((al-zero '((hot-gpu . 0) (warm-uma . 0) (cold-bitplane . 0) (packstore . 0) (total . 0))))
        (cf-assert-eq! "rej-inv-budget"
          (emmu-blueprint-admission-receipt-reason (admit-blueprint-residency-budget b-nh al-zero '()))
          'invalid-tier-budget)
        (cf-assert-eq! "rej-bad-val"
          (emmu-blueprint-admission-receipt-reason
            (admit-blueprint-residency-budget b-ok '((hot-gpu . "100") (total . 0)) '()))
          'malformed-tier-bytes)
        (cf-assert-eq! "rej-unknown-key"
          (emmu-blueprint-admission-receipt-reason
            (admit-blueprint-residency-budget b-ok '((rogue-tier . 10) (total . 0)) '()))
          'malformed-tier-bytes)
        (cf-assert-eq! "rej-bad-entry"
          (emmu-blueprint-admission-receipt-reason
            (admit-blueprint-residency-budget b-ok '(42) '()))
          'malformed-tier-bytes)
        (cf-assert-eq! "rej-neg-hot"
          (emmu-blueprint-admission-receipt-reason
            (admit-blueprint-residency-budget b-ok '((hot-gpu . -1) (warm-uma . 1) (total . 0)) '()))
          'negative-tier-bytes)
        (cf-assert-eq! "rej-neg-warm"
          (emmu-blueprint-admission-receipt-reason
            (admit-blueprint-residency-budget b-ok '((hot-gpu . 1) (warm-uma . -1) (total . 0)) '()))
          'negative-tier-bytes)
        (cf-assert-eq! "rej-neg-cold"
          (emmu-blueprint-admission-receipt-reason
            (admit-blueprint-residency-budget b-ok '((hot-gpu . 1) (cold-bitplane . -1) (total . 0)) '()))
          'negative-tier-bytes)
        (cf-assert-eq! "rej-neg-pack"
          (emmu-blueprint-admission-receipt-reason
            (admit-blueprint-residency-budget b-ok '((hot-gpu . 1) (packstore . -1) (total . 0)) '()))
          'negative-tier-bytes)
        (cf-assert-eq! "rej-part-mismatch"
          (emmu-blueprint-admission-receipt-reason
            (admit-blueprint-residency-budget b-ok '((hot-gpu . 100) (total . 999)) '()))
          'tier-partition-mismatch)
        (cf-assert-eq! "rej-bad-eff"
          (emmu-blueprint-admission-receipt-reason
            (admit-blueprint-residency-budget b-ok al-zero '(emmu/bad-effect)))
          'unknown-migration-effect)
        (cf-assert-eq! "rej-non-sym-eff"
          (emmu-blueprint-admission-receipt-reason
            (admit-blueprint-residency-budget b-ok al-zero '(123)))
          'unknown-migration-effect)
        (cf-assert-eq! "rej-hot-over"
          (emmu-blueprint-admission-receipt-reason
            (admit-blueprint-residency-budget b-ok '((hot-gpu . 9000) (total . 9000)) '()))
          'hot-gpu-budget-exceeded)
        (cf-assert-eq! "rej-warm-over"
          (emmu-blueprint-admission-receipt-reason
            (admit-blueprint-residency-budget b-ok '((warm-uma . 5000) (total . 5000)) '()))
          'warm-uma-budget-exceeded)
        (cf-assert-eq! "rej-cold-over"
          (emmu-blueprint-admission-receipt-reason
            (admit-blueprint-residency-budget b-ok '((cold-bitplane . 3000) (total . 3000)) '()))
          'cold-bitplane-budget-exceeded)
        (cf-assert-eq! "rej-pack-over"
          (emmu-blueprint-admission-receipt-reason
            (admit-blueprint-residency-budget b-ok '((packstore . 2000) (total . 2000)) '()))
          'packstore-budget-exceeded))))

  state-check!:
  (lambda (st _idx)
    (let* ((cap (cf-jint  (cf-jref st "hotCap")))
           (h   (cf-jint  (cf-jref st "hotReq")))
           (w   (cf-jint  (cf-jref st "warmReq")))
           (tot (cf-jint  (cf-jref st "totalReq")))
           (eff (cf-jbool (cf-jref st "effectValid")))
           (wf  (cf-jbool (cf-jref st "alistWellFormed")))
           (uo  (cf-jbool (cf-jref st "unsafeObserved")))
           (b   (make-emmu-tier-budget cap 8192 8192 8192))
           (r   (admit-blueprint-residency-budget
                  b `((hot-gpu . ,h) (warm-uma . ,w) (cold-bitplane . 0) (packstore . 0) (total . ,tot))
                  '(emmu/zero-copy-uma-map))))
      (cf-assert-false! "st-no-unsafe" uo)
      (cf-assert-true!  "st-eff"       eff)
      (cf-assert-true!  "st-wf"        wf)
      (cf-assert-true!  "st-admitted"  (emmu-blueprint-admission-receipt-admitted? r))
      (cf-assert-eq!    "st-reason"    (emmu-blueprint-admission-receipt-reason r) 'admitted)
      (cf-assert-eq!    "st-headroom"  (emmu-blueprint-admission-receipt-hot-gpu-headroom r) (fx- cap h))))

  concurrency-step!:
  (lambda (wid it)
    (let* ((b   (make-emmu-tier-budget 8192 8192 8192 8192))
           (h   (fx* (fxmodulo (fx+ wid it) 4) 1024))
           (w   512)
           (tot (fx+ h w))
           (r   (admit-blueprint-residency-budget
                  b `((hot-gpu . ,h) (warm-uma . ,w) (total . ,tot))
                  '(no-migration-needed))))
      (cf-assert-true! "w-admitted" (emmu-blueprint-admission-receipt-admitted? r))
      (cf-assert-eq!   "w-bad-rej"
        (emmu-blueprint-admission-receipt-reason
          (admit-blueprint-residency-budget b '((hot-gpu . "bad") (total . 0)) '()))
        'malformed-tier-bytes)))

  attack-check!:
  (lambda (final-st _doc)
    (let* ((cap (cf-jint (cf-jref final-st "hotCap")))
           (h   (cf-jint (cf-jref final-st "hotReq")))
           (w   (cf-jint (cf-jref final-st "warmReq")))
           (tot (cf-jint (cf-jref final-st "totalReq")))
           (b   (make-emmu-tier-budget cap 8192 8192 8192))
           (r-over (admit-blueprint-residency-budget
                     b `((hot-gpu . ,h) (warm-uma . ,w) (total . ,tot)) '()))
           (r-malf (admit-blueprint-residency-budget
                     b '((hot-gpu . "corrupt") (total . 0)) '())))
      (cf-assert-false! "attack-over-rejected" (emmu-blueprint-admission-receipt-admitted? r-over))
      (cf-assert-eq!    "attack-over-reason"   (emmu-blueprint-admission-receipt-reason r-over) 'hot-gpu-budget-exceeded)
      (cf-assert-false! "attack-malf-rejected" (emmu-blueprint-admission-receipt-admitted? r-malf))
      (cf-assert-eq!    "attack-malf-reason"   (emmu-blueprint-admission-receipt-reason r-malf) 'malformed-tier-bytes))))

(def (main . args)
  (conformance-funflow-main! RuntimeEmmuKvBlueprintAdmissionSafetySpec. args))
