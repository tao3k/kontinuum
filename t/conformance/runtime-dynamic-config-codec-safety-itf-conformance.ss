;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `runtime/config/dynamic-config-codec.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .o .@ object?)
        :tao3k/kontinuum/std/testing/conformance-funflow
        (only-in :tao3k/kontinuum/std/contracts/host-endpoints-and-paths-capability host-cache-subpath)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability
                 host-clock-now-s host-storage-delete-file)
        :tao3k/kontinuum/runtime/config/config-guard
        :tao3k/kontinuum/runtime/config/dynamic-config-codec)

(include "conformance-funflow-runner.ss")

(def (%assert-throws! label thunk)
  (let ((threw? #f))
    (with-catch (lambda (_e) (set! threw? #t)) thunk)
    (cf-assert-true! label threw?)))

(def (%fresh-dir)
  (host-cache-subpath
    (string-append "dc-codec-cf-"
                   (number->string (inexact->exact (truncate (* (host-clock-now-s) 1000000)))))))

(.def (RuntimeDynamicConfigCodecSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "runtime-dynamic-config-codec-safety"
  source-path:          "runtime/config/dynamic-config-codec.ss"
  boundary-probe-id:    "runtime-dynamic-config-codec-safety:bounds"
  concurrency-probe-id: "runtime-dynamic-config-codec-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. Eager POO sealing & timing/dir helpers
    (cf-assert-true! "sealed"  (dynamic-config-codec-sealed?))
    (cf-assert-true! "facade"  (object? DynamicConfigCodecContract.))
    (cf-assert-true! "zero-m"  (.@ DynamicConfigCodecContract. zero-raw-mutex?))
    (cf-assert-true! "now-us"  (> (dc-now-us) 0.0))
    (cf-assert-true! "mtime-m" (< (dc-file-mtime-sec "/nonexistent/path/dc-codec-test.json") 0.0))

    ;; 2. Deterministic C4 domain-stack composition precedence:
    ;;    UserCase > UserScheme > Evolution > DomainBase > BaseProfile
    (let* ((base (.o a: 1 b: 2 c: 3))
           (jlay (.o a: 10 b: 20))
           (elay (.o a: 100))
           (slay (.o a: 200 b: 25))
           (clay (.o a: 300))
           (st   (dc-compose-domain-stack base jlay slay elay clay))
           (st2  (dc-compose-opt base #f))
           (st3  (dc-compose-opt #f jlay)))
      (cf-assert-eq!   "prec-a"  (.@ st a) 300)
      (cf-assert-eq!   "prec-b"  (.@ st b) 25)
      (cf-assert-eq!   "prec-c"  (.@ st c) 3)
      (cf-assert-eq!   "opt-nf1" (.@ st2 a) 1)
      (cf-assert-eq!   "opt-nf2" (.@ st3 a) 10)
      (cf-assert-true!  "pred-ok"  (dc-domain-stack-precedence-valid? base st #f #f))
      (cf-assert-false! "pred-cm"  (dc-domain-stack-precedence-valid? base st #t #f))
      (cf-assert-false! "pred-rh"  (dc-domain-stack-precedence-valid? base st #f #t))
      (cf-assert-false! "pred-nb"  (dc-domain-stack-precedence-valid? 42 st #f #f)))

    ;; 3. Declarative JSON normalization: alias rewrite, tombstone rejection, cold-slot firewall
    (let ((dom (.o slot-aliases: (list (cons 'old-cap (cons 'max-cap (lambda (v) (* v 2)))))
                   retired-slots: '((dead-knob . ("removed" . max-cap)))
                   cold-slots: '(max-layers)))
          (cur (.o max-layers: 32 max-cap: 16)))
      (%assert-throws! "norm-nonht" (lambda () (dc-normalize-json-datum-for-domain dom cur '(1 2) #f)))
      (let-values (((out notes)
                    (dc-normalize-json-datum-for-domain
                      dom cur (hash ("old-cap" 8) ("max-layers" 32) ("extra" "ok")) #t)))
        (cf-assert-eq!   "ali-val" (hash-ref out "max-cap" 0) 16)
        (cf-assert-eq!   "cold-eq" (hash-ref out "max-layers" 0) 32)
        (cf-assert-eq!   "notes-n" (length notes) 1))
      ;; Cold-slot live mutation rejected when hot-swap? = #t, allowed when #f
      (%assert-throws! "cold-hot-rej"
        (lambda () (dc-normalize-json-datum-for-domain dom cur (hash ("max-layers" 64)) #t)))
      (let-values (((out2 _n2) (dc-normalize-json-datum-for-domain dom cur (hash ("max-layers" 64)) #f)))
        (cf-assert-eq! "cold-boot-ok" (hash-ref out2 "max-layers" 0) 64))
      ;; Retired tombstone always rejected
      (%assert-throws! "retired-rej"
        (lambda () (dc-normalize-json-datum-for-domain dom cur (hash ("dead-knob" 1)) #f))))

    ;; 4. Scheme POO overlay compilation (`poo-overlay`, `$computed`, alist, fail-closed rejections)
    (let* ((ov  (dc-compile-scheme-layer "(poo-overlay (x 7) ($computed y (lambda (self super) (+ (.@ self x) 3))))"))
           (al  (dc-compile-scheme-layer "'((k . 99))"))
           (cmp (dc-compose-opt al ov)))
      (cf-assert-eq! "ov-x" (.@ ov x) 7)
      (cf-assert-eq! "ov-y" (.@ ov y) 10)
      (cf-assert-eq! "al-k" (.@ cmp k) 99))
    (%assert-throws! "scm-empty"  (lambda () (dc-compile-scheme-layer "")))
    (%assert-throws! "scm-nonstr" (lambda () (dc-compile-scheme-layer 123)))
    (%assert-throws! "scm-ws"     (lambda () (dc-compile-scheme-layer "   ")))
    (%assert-throws! "scm-bad"    (lambda () (dc-compile-scheme-layer "42")))
    (%assert-throws! "scm-badcl"  (lambda () (dc-compile-scheme-layer "(poo-overlay (123 4))")))

    ;; 5. Slash splitter & `<config-dir>/interface.ss` parser
    (cf-assert-true!  "split-1" (equal? (dc-str-split-slash "/a/b//c/") '("a" "b" "c")))
    (cf-assert-true!  "split-0" (equal? (dc-str-split-slash "") '()))
    (%assert-throws!  "split-bad" (lambda () (dc-str-split-slash 99)))
    (let* ((dir   (%fresh-dir))
           (ifile (config-confine-path! dir "interface.ss")))
      (dc-ensure-dir! dir)
      (config-atomic-write-string! ifile "(config-interface (domain d1 (json \"base.json\") (scheme \"ovr.ss\")))")
      (let ((parsed (dynamic-config-parse-dir-interface dir)))
        (cf-assert-eq!   "dir-n"   (length parsed) 1)
        (cf-assert-eq!   "dir-id"  (caar parsed) 'd1)
        (cf-assert-true! "dir-mt"  (>= (dc-file-mtime-sec ifile) 0.0)))
      ;; Traversal inside interface.ss must fail closed
      (config-atomic-write-string! ifile "(config-interface (domain d1 (json \"../escape.json\")))")
      (%assert-throws! "dir-esc" (lambda () (dynamic-config-parse-dir-interface dir)))
      (host-storage-delete-file ifile))

    ;; 6. Unresolved model profile summary projection
    (let ((h (dc-model-profile-summary-hash 'nonexistent-model-profile-xyz)))
      (cf-assert-false! "prof-unres" (hash-ref h "resolved" #t))))

  worker-step!:
  (lambda (_ctx wid _iter)
    (cf-assert-true! "p8-seal" (dynamic-config-codec-sealed?))
    (let* ((base (.o a: wid b: 1))
           (lay  (.o a: (fx+ wid 10)))
           (st   (dc-compose-domain-stack base lay #f #f #f)))
      (cf-assert-eq!   "p8-a"   (.@ st a) (fx+ wid 10))
      (cf-assert-true! "p8-val" (dc-domain-stack-precedence-valid? base st #f #f))))

  check-state!:
  (lambda (st tag)
    (let ((layers (cf-st-get st "composedLayers" 0))
          (coldm  (cf-st-get st "coldMutated" #t))
          (ret    (cf-st-get st "retiredTombstoneHit" #t))
          (sealed (cf-st-get st "contractSealed" #f))
          (unsafe (cf-st-get st "unsafeObserved" #t)))
      (cf-assert-true!  (string-append tag ":lay-lo") (and (fixnum? layers) (fx>= layers 1)))
      (cf-assert-true!  (string-append tag ":lay-hi") (fx<= layers 5))
      (cf-assert-false! (string-append tag ":cold")   coldm)
      (cf-assert-false! (string-append tag ":ret")    ret)
      (cf-assert-true!  (string-append tag ":seal")   sealed)
      (cf-assert-false! (string-append tag ":unsafe") unsafe)
      (cf-assert-true!  (string-append tag ":live")
        (dc-domain-stack-precedence-valid? (.o x: 1) (.o x: 2) coldm ret)))))

(def (main . args)
  (conformance-funflow-main! RuntimeDynamicConfigCodecSafetySpec. args))
