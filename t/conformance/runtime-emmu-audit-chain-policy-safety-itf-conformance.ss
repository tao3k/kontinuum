;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `runtime/emmu-kv/audit-chain-policy-reload.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/testing/conformance-funflow
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability
                 host-storage-call-with-input-file
                 host-storage-call-with-output-file
                 host-storage-delete-file
                 host-storage-file-exists?
                 host-storage-path-expand)
        :tao3k/kontinuum/runtime/emmu-kv/audit-chain-policy-reload)

(include "conformance-funflow-runner.ss")

(def (%read-all-str path)
  (host-storage-call-with-input-file path
    (lambda (p) (read-line p #f))))

(def (%clean-audit-dir! dir)
  (for-each (lambda (fn)
              (let ((p (host-storage-path-expand fn dir)))
                (when (host-storage-file-exists? p)
                  (host-storage-delete-file p))))
            '("emmu-audit.jsonl" "emmu-audit.jsonl.1")))

(def (%replace-first-char s old-ch new-ch)
  (let* ((n (string-length s))
         (out (string-copy s)))
    (let lp ((i 0))
      (when (fx< i n)
        (if (char=? (string-ref out i) old-ch)
          (string-set! out i new-ch)
          (lp (fx+ i 1)))))
    out))

(.def (RuntimeEmmuAuditChainPolicySafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "runtime-emmu-audit-chain-policy-safety"
  source-path:          "runtime/emmu-kv/audit-chain-policy-reload.ss"
  boundary-probe-id:    "runtime-emmu-audit-chain-policy-safety:bounds"
  concurrency-probe-id: "runtime-emmu-audit-chain-policy-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. Capabilities, sealed LUTs, and closed 6-kind event alphabet
    (cf-assert-eq!    "caps-31"   (audit-chain-policy-reload-caps) 31)
    (cf-assert-true!  "has-acpr"  (emmu-has-audit-chain-policy-reload?))
    (cf-assert-true!  "sealed"    (audit-chain-policy-reload-sealed?))
    (for-each (lambda (k)
                (cf-assert-true! "kind-sym-ok" (audit-chain-event-kind-valid? k))
                (cf-assert-true! "kind-str-ok" (audit-chain-event-kind-valid? (symbol->string k))))
              '(quota-admit quota-reject policy-reload sighup-reload drain-seal operator-note))
    (cf-assert-false! "kind-bad-sym" (audit-chain-event-kind-valid? 'unknown))
    (cf-assert-false! "kind-bad-str" (audit-chain-event-kind-valid? "unknown"))
    (cf-assert-false! "kind-bad-int" (audit-chain-event-kind-valid? 99))

    ;; 2. Policy limits validator boundaries
    (cf-assert-true!  "lim-ok"     (audit-chain-policy-limits-valid? 4 1024 64 256))
    (cf-assert-false! "lim-ms-0"   (audit-chain-policy-limits-valid? 0 1024 64 256))
    (cf-assert-false! "lim-mb-0"   (audit-chain-policy-limits-valid? 4 0 64 256))
    (cf-assert-false! "lim-mt-0"   (audit-chain-policy-limits-valid? 4 1024 0 256))
    (cf-assert-false! "lim-ma-255" (audit-chain-policy-limits-valid? 4 1024 64 255))
    (cf-assert-false! "lim-ms-ovr" (audit-chain-policy-limits-valid? 1048577 1024 64 256))

    ;; 3. Controller construction, append, sanitization, rotation, verify & tamper
    (let ((dir (string-append "/tmp/kont-acpr-cf-" (number->string (##os-getpid)))))
      (%clean-audit-dir! dir)
      (unwind-protect
        (begin
          ;; Constructor fail-closed rejections
          (cf-assert-true! "ctor-empty-dir"
            (cf-rejects-error? (lambda () (make-audit-chain-policy-controller ""))))
          (cf-assert-true! "ctor-zero-epoch"
            (cf-rejects-error? (lambda () (make-audit-chain-policy-controller dir policy-epoch: 0))))
          (cf-assert-true! "ctor-bad-ms"
            (cf-rejects-error? (lambda () (make-audit-chain-policy-controller dir max-sessions: 0))))
          (cf-assert-true! "ctor-small-audit"
            (cf-rejects-error? (lambda () (make-audit-chain-policy-controller dir max-audit-bytes: 128))))

          (let ((ctrl (make-audit-chain-policy-controller dir
                        policy-epoch: 1 max-sessions: 4 max-bytes: 65536
                        max-tokens: 2048 max-audit-bytes: 800)))
            (cf-assert-true! "ctrl-pred" (AuditChainPolicyController? ctrl))
            (cf-assert-eq!   "ctrl-ep"   (AuditChainPolicyController-policy-epoch ctrl) 1)
            ;; Invalid append rejections
            (cf-assert-true! "app-bad-kind"
              (cf-rejects-error? (lambda () (append-emmu-audit-entry! ctrl 1 'bogus 200 "x"))))
            (cf-assert-true! "app-neg-ten"
              (cf-rejects-error? (lambda () (append-emmu-audit-entry! ctrl -1 'quota-admit 200 "x"))))
            (cf-assert-true! "app-neg-st"
              (cf-rejects-error? (lambda () (append-emmu-audit-entry! ctrl 1 'quota-admit -1 "x"))))

            ;; Append clean + sanitized (quotes/backslash/newline) + 3-byte UTF-8 + trigger `.1` rotation
            (let* ((r1 (append-emmu-audit-entry! ctrl 7 'quota-admit 200 "a"))
                   (r2 (append-emmu-audit-entry! ctrl 7 'quota-reject 429 "quote\"slash\\nl\nend"))
                   (r3 (append-emmu-audit-entry! ctrl 7 'drain-seal 200 (string (integer->char #x2603))))
                   (r4 (append-emmu-audit-entry! ctrl 7 'operator-note 200 "post-rotation-entry"))
                   (v1 (verify-emmu-audit-chain ctrl)))
              (cf-assert-eq!   "r1-seq" (cdr (assq 'seq r1)) 1)
              (cf-assert-eq!   "r2-seq" (cdr (assq 'seq r2)) 2)
              (cf-assert-eq!   "r3-seq" (cdr (assq 'seq r3)) 3)
              (cf-assert-eq!   "r3-utf8-3b"
                (fx- (cdr (assq 'file-bytes r3)) (cdr (assq 'file-bytes r1)))
                1)
              (cf-assert-eq!   "r4-seq" (cdr (assq 'seq r4)) 4)
              (cf-assert-true! "rot-gt0" (> (AuditChainPolicyController-rotations-total ctrl) 0))
              (cf-assert-true! "v1-ok"  (cdr (assq 'valid? v1)))
              (cf-assert-eq!   "v1-st"  (cdr (assq 'status v1)) 'ok)
              (cf-assert-eq!   "v1-cnt" (cdr (assq 'entries-verified v1)) 4))

            ;; Policy reload: valid upgrade, stale epoch 409, invalid limits 400
            (let ((rel-ok  (apply-emmu-policy-reload! ctrl 7 2 8 131072 4096 2048))
                  (rel-st  (apply-emmu-policy-reload! ctrl 7 2 8 131072 4096 2048))
                  (rel-bad (apply-emmu-policy-reload! ctrl 7 3 0 131072 4096 2048)))
              (cf-assert-true!  "rel-ok-ap" (cdr (assq 'applied? rel-ok)))
              (cf-assert-eq!    "rel-ok-ep" (cdr (assq 'policy-epoch rel-ok)) 2)
              (cf-assert-false! "rel-st-ap" (cdr (assq 'applied? rel-st)))
              (cf-assert-eq!    "rel-st-cd" (cdr (assq 'http-status rel-st)) 409)
              (cf-assert-false! "rel-bd-ap" (cdr (assq 'applied? rel-bad)))
              (cf-assert-eq!    "rel-bd-cd" (cdr (assq 'http-status rel-bad)) 400))

            ;; Staged SIGHUP policy poll with zero pending signals -> triggered? #f
            (cf-assert-true! "stage-ok" (stage-pending-sighup-policy! ctrl 16 262144 8192 2048))
            (let ((sp (poll-and-apply-sighup-policy-reload! ctrl 7))
                  (tl (audit-chain-policy-telemetry ctrl)))
              (cf-assert-false! "sighup-none" (cdr (assq 'triggered? sp)))
              (cf-assert-eq!    "tel-ep"      (cdr (assq 'policy-epoch tl)) 2)
              (cf-assert-eq!    "tel-ap"      (cdr (assq 'reloads-applied tl)) 1)
              (cf-assert-eq!    "tel-rj"      (cdr (assq 'reloads-rejected tl)) 2))

            ;; Chain valid before tamper, then 1-char tamper -> 422 hash-tamper
            (let ((v2 (verify-emmu-audit-chain ctrl)))
              (cf-assert-true! "v2-ok" (cdr (assq 'valid? v2))))
            (let* ((act-p (host-storage-path-expand "emmu-audit.jsonl" dir))
                   (raw   (%read-all-str act-p))
                   (bad   (%replace-first-char raw #\p #\P)))
              (host-storage-call-with-output-file [path: act-p create: 'maybe truncate: #t]
                (lambda (p) (display bad p)))
              (let ((vt (verify-emmu-audit-chain ctrl)))
                (cf-assert-false! "vt-bad" (cdr (assq 'valid? vt)))
                (cf-assert-eq!    "vt-422" (cdr (assq 'http-status vt)) 422)))))
        (%clean-audit-dir! dir))))

  worker-step!:
  (lambda (_ctx wid iter)
    (let ((dir (string-append "/tmp/kont-acpr-cf-p8-" (number->string (##os-getpid))
                              "-" (number->string wid) "-" (number->string iter))))
      (%clean-audit-dir! dir)
      (unwind-protect
        (let ((ctrl (make-audit-chain-policy-controller dir max-audit-bytes: 1024)))
          (append-emmu-audit-entry! ctrl (fx+ wid 1) 'quota-admit 200 "w-entry")
          (let ((rel (apply-emmu-policy-reload! ctrl (fx+ wid 1) 2 8 65536 1024 1024))
                (ver (verify-emmu-audit-chain ctrl)))
            (cf-assert-true! "p8-sealed" (audit-chain-policy-reload-sealed?))
            (cf-assert-true! "p8-rel-ok" (cdr (assq 'applied? rel)))
            (cf-assert-true! "p8-ver-ok" (cdr (assq 'valid? ver)))))
        (%clean-audit-dir! dir))))

  check-state!:
  (lambda (st tag)
    (let ((ecnt  (cf-state-int st "eventKindCount"))
          (bad?  (cf-state-bool st "tamperOrStaleEpochAdmitted"))
          (seal? (cf-state-bool st "auditPolicySealed"))
          (uns?  (cf-state-bool st "unsafeObserved")))
      (cf-assert-eq!    (string-append tag ":event-kinds") ecnt 6)
      (cf-assert-false! (string-append tag ":no-bad") bad?)
      (cf-assert-true!  (string-append tag ":sealed") (and seal? (audit-chain-policy-reload-sealed?)))
      (cf-assert-false! (string-append tag ":no-unsafe") uns?))))

(def (main . args)
  (conformance-funflow-main! RuntimeEmmuAuditChainPolicySafetySpec. args))
