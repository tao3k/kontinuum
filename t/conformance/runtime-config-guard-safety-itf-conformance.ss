;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `runtime/config/config-guard.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .o .@ object?)
        :tao3k/kontinuum/std/testing/conformance-funflow
        (only-in :tao3k/kontinuum/std/contracts/host-endpoints-and-paths-capability host-cache-subpath)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability
                 host-clock-now-s host-storage-file-exists? host-storage-delete-file)
        :tao3k/kontinuum/runtime/config/config-guard)

(include "conformance-funflow-runner.ss")

(def (%fresh-cfg-dir)
  (host-cache-subpath
    (string-append "config-guard-cf-"
                   (number->string (inexact->exact (truncate (* (host-clock-now-s) 1000000)))))))

(def (%assert-throws! label thunk)
  (let ((threw? #f))
    (with-catch (lambda (_e) (set! threw? #t)) thunk)
    (cf-assert-true! label threw?)))

(.def (RuntimeConfigGuardSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "runtime-config-guard-safety"
  source-path:          "runtime/config/config-guard.ss"
  boundary-probe-id:    "runtime-config-guard-safety:bounds"
  concurrency-probe-id: "runtime-config-guard-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. Eager POO sealing & fault counter reset
    (cf-assert-true! "sealed"  (config-guard-sealed?))
    (cf-assert-true! "facade"  (object? ConfigGuardContract.))
    (cf-assert-true! "c-conf"  (.@ ConfigGuardContract. fail-closed-path-confinement?))
    (reset-config-guard-fault-count!)
    (cf-assert-eq!   "flt-0"   (config-guard-fault-count) 0)

    ;; 2. Strict identifier symbol validation (valid vs traversal/empty/non-symbol/slash/dotdot)
    (cf-assert-true!  "id-ok1"  (config-safe-identifier-symbol? 'my_profile-1.0))
    (cf-assert-true!  "id-ok2"  (config-safe-identifier-symbol? 'A0))
    (cf-assert-false! "id-dot"  (config-safe-identifier-symbol? '|.|))
    (cf-assert-false! "id-dd"   (config-safe-identifier-symbol? '|..|))
    (cf-assert-false! "id-mid"  (config-safe-identifier-symbol? 'a..b))
    (cf-assert-false! "id-sl"   (config-safe-identifier-symbol? 'a/b))
    (cf-assert-false! "id-bs"   (config-safe-identifier-symbol? '|a\b|))
    (cf-assert-false! "id-emp"  (config-safe-identifier-symbol? '||))
    (cf-assert-false! "id-str"  (config-safe-identifier-symbol? "abc"))

    ;; 3. Path confinement: reject empty, NUL, backslash, `..`, root escape; admit clean subpath + `.` segment
    (let ((base (%fresh-cfg-dir)))
      (%assert-throws! "cf-bad-base" (lambda () (config-confine-path! "" "a.json")))
      (%assert-throws! "cf-bad-raw"  (lambda () (config-confine-path! base "")))
      (%assert-throws! "cf-nul"      (lambda () (config-confine-path! base (string-append "a" (string #\nul) "b"))))
      (%assert-throws! "cf-bs"       (lambda () (config-confine-path! base "a\\b.json")))
      (%assert-throws! "cf-dotdot"   (lambda () (config-confine-path! base "../escape.json")))
      (%assert-throws! "cf-mid-dd"   (lambda () (config-confine-path! base "sub/../../escape.json")))
      (%assert-throws! "cf-ext-abs"  (lambda () (config-confine-path! base "/etc/passwd")))
      (let* ((p1 (config-confine-path! base "sub/./cfg.json"))
             (p2 (config-atomic-write-string! p1 "{\"k\":1}")))
        (cf-assert-true! "p1-eq-p2" (string=? p1 p2))
        (cf-assert-true! "p1-exists" (host-storage-file-exists? p1))
        (cf-assert-true! "p1-content" (string=? (read-file-string p1) "{\"k\":1}"))
        ;; Confinement also succeeds when base-dir exists on disk (exercises ancestor normalization)
        (let ((p3 (config-confine-path! base "sub/cfg.json")))
          (cf-assert-true! "p3-eq-p1" (string=? p3 p1)))
        ;; Exact sibling prefix `/abs-base-evil/x.json` must NOT pass `/abs-base` prefix check
        (let ((abs-root (substring p1 0 (fx- (string-length p1) (string-length "/sub/cfg.json")))))
          (%assert-throws! "cf-sib-esc" (lambda () (config-confine-path! base (string-append abs-root "-evil/x.json")))))
        (host-storage-delete-file p1)))

    ;; 4. Retired slot tombstone rejection & cold-slot immutability checks
    (let ((dom (.o retired-slots: '((legacy-foo . ("deprecated" . new-bar)))
                   cold-slots: '(max-layers)))
          (good-layer (.o new-bar: 42))
          (bad-layer  (.o legacy-foo: 1))
          (cur-p      (.o max-layers: 32 hot-budget: 10))
          (same-p     (.o max-layers: 32 hot-budget: 20))
          (mut-p      (.o max-layers: 64 hot-budget: 20))
          (drop-p     (.o hot-budget: 20)))
      (config-verify-scheme-layer-retired! dom good-layer)
      (%assert-throws! "ret-reject" (lambda () (config-verify-scheme-layer-retired! dom bad-layer)))
      (config-verify-cold-slots-immutable! dom cur-p same-p #t)
      (config-verify-cold-slots-immutable! dom cur-p mut-p #f)
      (%assert-throws! "cold-mut"  (lambda () (config-verify-cold-slots-immutable! dom cur-p mut-p #t)))
      (%assert-throws! "cold-drop" (lambda () (config-verify-cold-slots-immutable! dom cur-p drop-p #t))))

    ;; 5. Trial metrics bounded validation (all failure classes + boundary exact equality)
    (let-values (((ok1 r1 _m1) (config-verify-trial-metrics #t 10 500 100 256 10)))
      (cf-assert-true! "tm-ok-eq" ok1)
      (cf-assert-eq!   "tm-ok-r"  r1 'ok))
    (let-values (((ok0 r0 _m0) (config-verify-trial-metrics #t 0 0 0 0 0)))
      (cf-assert-true! "tm-zero-ok" ok0)
      (cf-assert-eq!   "tm-zero-r"  r0 'ok))
    (let-values (((ok r _) (config-verify-trial-metrics 'yes 5 10 10 10 10)))
      (cf-assert-false! "tm-nb" ok) (cf-assert-eq! "tm-nb-r" r 'goodhart-rolled-back))
    (let-values (((ok r _) (config-verify-trial-metrics #f 5 10 10 10 10)))
      (cf-assert-false! "tm-unv" ok) (cf-assert-eq! "tm-unv-r" r 'goodhart-rolled-back))
    (let-values (((ok r _) (config-verify-trial-metrics #t 5 10 10 10 -1)))
      (cf-assert-false! "tm-badmax1" ok) (cf-assert-eq! "tm-badmax1-r" r 'stutter-rolled-back))
    (let-values (((ok r _) (config-verify-trial-metrics #t 5 10 10 10 101)))
      (cf-assert-false! "tm-badmax2" ok) (cf-assert-eq! "tm-badmax2-r" r 'stutter-rolled-back))
    (let-values (((ok r _) (config-verify-trial-metrics #t -1 10 10 10 10)))
      (cf-assert-false! "tm-negj" ok) (cf-assert-eq! "tm-negj-r" r 'stutter-rolled-back))
    (let-values (((ok r _) (config-verify-trial-metrics #t 101 10 10 10 100)))
      (cf-assert-false! "tm-hi-j" ok) (cf-assert-eq! "tm-hi-j-r" r 'stutter-rolled-back))
    (let-values (((ok r _) (config-verify-trial-metrics #t 11 10 10 10 10)))
      (cf-assert-false! "tm-overj" ok) (cf-assert-eq! "tm-overj-r" r 'stutter-rolled-back))
    (let-values (((ok r _) (config-verify-trial-metrics #t 5 -1 10 10 10)))
      (cf-assert-false! "tm-negs" ok) (cf-assert-eq! "tm-negs-r" r 'pareto-rolled-back))
    (let-values (((ok r _) (config-verify-trial-metrics #t 5 10 -1 10 10)))
      (cf-assert-false! "tm-nege" ok) (cf-assert-eq! "tm-nege-r" r 'goodhart-rolled-back))
    (let-values (((ok r _) (config-verify-trial-metrics #t 5 10 10 -1 10)))
      (cf-assert-false! "tm-negr" ok) (cf-assert-eq! "tm-negr-r" r 'goodhart-rolled-back))

    ;; 6. Regime cold-slot lock policy
    (cf-assert-true!  "reg-cold-f" (config-regime-strict-cold-lock? 'cold-novelty #f))
    (cf-assert-true!  "reg-cold-t" (config-regime-strict-cold-lock? 'cold-novelty #t))
    (cf-assert-true!  "reg-rec-t"  (config-regime-strict-cold-lock? 'recurrent-barrier #t))
    (cf-assert-false! "reg-rec-f"  (config-regime-strict-cold-lock? 'recurrent-barrier #f)))

  worker-step!:
  (lambda (_ctx wid _iter)
    (let ((base (host-cache-subpath "config-guard-p8-shared")))
      (cf-assert-true! "p8-seal" (config-guard-sealed?))
      (cf-assert-true! "p8-id"   (config-safe-identifier-symbol? 'worker-slot_1))
      (cf-assert-true! "p8-lock" (config-regime-strict-cold-lock? 'cold-novelty #f))
      (let ((p (config-confine-path! base (string-append "w" (number->string wid) "/c.json"))))
        (cf-assert-true! "p8-str" (string? p)))))

  check-state!:
  (lambda (st tag)
    (let ((jit    (cf-st-get st "trialJitterPct" 0))
          (maxj   (cf-st-get st "maxJitterPct" 10))
          (cold   (cf-st-get st "coldNoveltyLocked" #f))
          (trav   (cf-st-get st "traversalEscapeObserved" #t))
          (sealed (cf-st-get st "contractSealed" #f))
          (unsafe (cf-st-get st "unsafeObserved" #t)))
      (cf-assert-true!  (string-append tag ":j-lo")   (and (fixnum? jit) (fx>= jit 0)))
      (cf-assert-true!  (string-append tag ":j-le")   (and (fixnum? maxj) (fx<= jit maxj)))
      (cf-assert-true!  (string-append tag ":max-le") (fx<= maxj 100))
      (cf-assert-true!  (string-append tag ":cold")   cold)
      (cf-assert-false! (string-append tag ":trav")   trav)
      (cf-assert-true!  (string-append tag ":seal")   sealed)
      (cf-assert-false! (string-append tag ":unsafe") unsafe)
      (let-values (((ok? rsn _msg) (config-verify-trial-metrics #t jit 100 10 64 maxj)))
        (cf-assert-true! (string-append tag ":live-tm")  ok?)
        (cf-assert-eq!   (string-append tag ":live-rsn") rsn 'ok)))))

(def (main . args)
  (conformance-funflow-main! RuntimeConfigGuardSafetySpec. args))
