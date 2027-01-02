;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `kernel/tile-crucible/formal-cas.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .o .@ .cc)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/kernel/tile-crucible/formal-cas)

(include "conformance-funflow-runner.ss")

(def (%make-temp-dir tag)
  (let ((dir (string-append "/tmp/kont-formal-cas-cf-" tag "-"
                            (number->string (inexact->exact (round (* 1000.0 (time->seconds (current-time)))))))))
    (create-directory* dir)
    dir))

(def (%write-text-file path content)
  (call-with-output-file path (lambda (p) (display content p))))

(def (%make-unit uid nid fpath runner)
  (.cc FormalProofUnitBase.
    unit-id:      uid
    node-id:      nid
    family:       'lean
    role:         'suite
    proof-files:  (list fpath)
    flags:        '("-DwarningAsError=true")
    expected-rc:  0
    tool-ver-ovr: "lean-4.34-hermetic"
    runner-fn:    runner))

(.def (TileCrucibleFormalCasSpec. @ ConformanceFunflowSpec.)
  target-name:          "tile-crucible-formal-cas-gate-safety"
  source-path:          "kernel/tile-crucible/formal-cas.ss"
  boundary-probe-id:    "tile-crucible-formal-cas-gate-safety:l1-l2-cas-path-traversal-and-dag-gate-bounds"
  concurrency-probe-id: "tile-crucible-formal-cas-gate-safety:concurrent-8thread-fingerprint-and-l1-cas-storm"
  attack-probe-id:      "tile-crucible-formal-cas-gate-safety:attack:path-traversal-duplicate-node-or-empty-proofs-bypass"
  worker-threads:       8
  worker-iters:         5

  replay-state!:
  (lambda (st)
    (let ((tot  (cf-jint (cf-jref st "totalUnits")))
          (l1h  (cf-jint (cf-jref st "l1Hits")))
          (l2h  (cf-jint (cf-jref st "l2Hits")))
          (ex   (cf-jint (cf-jref st "executedUnits")))
          (dups (cf-jint (cf-jref st "duplicateIds")))
          (ptb  (cf-jref st "pathTraversalBlocked"))
          (pok  (cf-jref st "premiseOk")))
      (cf-assert-true! "trace-tot-pos" (fx>= tot 1))
      (cf-assert-eq! "trace-accounting" (fx+ l1h (fx+ l2h ex)) tot)
      (cf-assert-eq! "trace-zero-dups" dups 0)
      (cf-assert-true! "trace-ptb" (eq? ptb #t))
      (cf-assert-true! "trace-premise" (eq? pok #t))
      ;; Verify path traversal is blocked on live module
      (cf-assert-eq! "trace-live-traversal-blocked"
        (formal-cas-disk-hit? "/tmp" 'lean/Test "../escape") #f)))

  boundary-check!:
  (lambda ()
    (reset-tile-formal-cas-fault-count!)
    (let* ((tmp  (%make-temp-dir "bound"))
           (f1   (string-append tmp "/proof1.lean"))
           (f2   (string-append tmp "/proof2.lean"))
           (cas  (string-append tmp "/cas"))
           (u1   (%make-unit 'u1 'lean/Unit1 f1 (lambda (_u) #t)))
           (u2   (%make-unit 'u2 'lean/Unit2 f2 (lambda (_u) #t))))
      (%write-text-file f1 "theorem t1 : 1 = 1 := rfl\n")
      (%write-text-file f2 "theorem t2 : 2 = 2 := rfl\n")
      ;; 1. Path traversal & fingerprint hex hardening
      (cf-assert-eq! "node-path-ok"
        (formal-cas-node-path cas "sha256:abcdef0123456789")
        (string-append cas "/nodes/abcdef0123456789.ss"))
      (cf-assert-true! "node-path-rejects-dotdot"
        (cf-rejects-error? (lambda () (formal-cas-node-path cas "../etc/passwd"))))
      (cf-assert-true! "node-path-rejects-slash"
        (cf-rejects-error? (lambda () (formal-cas-node-path cas "sha256:a/b"))))
      (cf-assert-true! "node-path-rejects-empty-fp"
        (cf-rejects-error? (lambda () (formal-cas-node-path cas ""))))
      (cf-assert-true! "node-path-rejects-empty-dir"
        (cf-rejects-error? (lambda () (formal-cas-node-path "" "sha256:abcd"))))
      (cf-assert-eq! "disk-hit-rejects-traversal" (formal-cas-disk-hit? cas 'lean/Unit1 "../evil") #f)

      ;; 2. Receipt write/read & corrupt receipt fault accounting
      (let* ((fp1 (compute-formal-unit-fingerprint u1))
             (fp2 (compute-formal-unit-fingerprint u2)))
        (cf-assert-true! "fp-deterministic" (string=? fp1 (compute-formal-unit-fingerprint u1)))
        (cf-assert-true! "fp-distinct" (not (string=? fp1 fp2)))
        ;; Quint unit fingerprint exercises `%quint-flag->env-val` on both >=14 and <14 flags
        (let* ((uq (.cc FormalProofUnitBase.
                     unit-id: 'uq node-id: 'quint/SimUnit family: 'quint role: 'sim
                     proof-files: (list f1)
                     flags: '("--max-steps=25" "--max-samples=2000" "--seed=1")
                     invariant: "invAll"
                     expected-rc: 0
                     tool-ver-ovr: "quint-0.25-hermetic"
                     runner-fn: (lambda (_u) #t)))
               (fpq (compute-formal-unit-fingerprint uq)))
          (cf-assert-true! "quint-fp-str" (and (string? fpq) (fx> (string-length fpq) 7)))
          (cf-assert-true! "quint-fp-det" (string=? fpq (compute-formal-unit-fingerprint uq))))
        (formal-cas-write-receipt! cas fp1 `((id . lean/Unit1) (fingerprint . ,fp1) (status . ok)))
        (cf-assert-eq! "disk-hit-ok" (formal-cas-disk-hit? cas 'lean/Unit1 fp1) #t)
        (cf-assert-eq! "disk-hit-wrong-id" (formal-cas-disk-hit? cas 'lean/Unit2 fp1) #f)
        (let ((bad-fp "sha256:badcorrupt001"))
          (formal-cas-write-receipt! cas bad-fp '(1 2 3))
          (cf-assert-eq! "disk-hit-non-alist" (formal-cas-disk-hit? cas 'lean/Unit1 bad-fp) #f)))

      ;; 3. Fail-closed gate rejections
      (let* ((r-pol (evaluate-formal-funflow-gate! (list u1) policy: 'bogus cas-dir: cas))
             (r-bad (evaluate-formal-funflow-gate! (list 42) policy: 'cas-skip-unchanged cas-dir: cas))
             (r-dup (evaluate-formal-funflow-gate! (list u1 u1) policy: 'cas-skip-unchanged cas-dir: cas))
             (u-emp (.cc FormalProofUnitBase. unit-id: 'ue node-id: 'lean/Empty proof-files: '() tool-ver-ovr: "v1" runner-fn: (lambda (_u) #t)))
             (r-emp (evaluate-formal-funflow-gate! (list u-emp) policy: 'cas-skip-unchanged cas-dir: cas))
             (u-mis (%make-unit 'um 'lean/Missing (string-append tmp "/does-not-exist.lean") (lambda (_u) #t)))
             (r-mis (evaluate-formal-funflow-gate! (list u-mis) policy: 'cas-skip-unchanged cas-dir: cas))
             (r-nil-ok (evaluate-formal-funflow-gate! '() policy: 'cas-skip-unchanged cas-dir: cas premise-bridge: (lambda () #t)))
             (f-before (tile-formal-cas-fault-count))
             (r-nil-err (evaluate-formal-funflow-gate! '() policy: 'cas-skip-unchanged cas-dir: cas premise-bridge: (lambda () (error "boom")))))
        (cf-assert-eq! "bad-policy-reason" (.@ r-pol reason) 'invalid-formal-policy)
        (cf-assert-eq! "bad-unit-reason" (.@ r-bad reason) 'invalid-formal-proof-unit)
        (cf-assert-eq! "dup-node-reason" (.@ r-dup reason) 'duplicate-formal-node-id)
        (cf-assert-eq! "empty-files-reason" (.@ r-emp reason) 'empty-formal-proof-files)
        (cf-assert-eq! "missing-file-reason" (.@ r-mis reason) 'missing-formal-proof-file)
        (cf-assert-eq! "empty-units-admit" (.@ r-nil-ok admitted?) #t)
        (cf-assert-eq! "empty-units-premise-err" (.@ r-nil-err admitted?) #f)
        (cf-assert-true! "empty-units-fault-counted" (fx> (tile-formal-cas-fault-count) f-before)))

      ;; 4. Full L1/L2 CAS lifecycle + receipt-only + force-cold + runner/premise failures
      (let* ((cas2 (string-append tmp "/cas2"))
             (l1   ((.@ TileFormalL1CacheDomain. make-store) 64 name: 'cf-l1))
             (r-ro-cold (evaluate-formal-funflow-gate! (list u1 u2) policy: 'receipt-only l1-store: l1 cas-dir: cas2))
             (r-cold    (evaluate-formal-funflow-gate! (list u1 u2) policy: 'cas-skip-unchanged l1-store: l1 cas-dir: cas2 premise-bridge: (lambda () #t)))
             (r-l1      (evaluate-formal-funflow-gate! (list u1 u2) policy: 'cas-skip-unchanged l1-store: l1 cas-dir: cas2 premise-bridge: (lambda () #t))))
        (cf-assert-eq! "ro-cold-reject" (.@ r-ro-cold reason) 'missing-formal-cas-receipt)
        (cf-assert-eq! "cold-admitted" (.@ r-cold admitted?) #t)
        (cf-assert-eq! "cold-executed-2" (.@ r-cold executed-count) 2)
        (cf-assert-eq! "warm-l1-hits" (.@ r-l1 l1-hits) 2)
        (cf-assert-eq! "warm-l1-exec-0" (.@ r-l1 executed-count) 0)
        ;; Reset L1 -> must hit L2 disk CAS!
        (reset-tile-formal-l1-cache! l1)
        (let* ((r-l2 (evaluate-formal-funflow-gate! (list u1 u2) policy: 'cas-skip-unchanged l1-store: l1 cas-dir: cas2))
               (r-ro-warm (evaluate-formal-funflow-gate! (list u1 u2) policy: 'receipt-only l1-store: l1 cas-dir: cas2))
               (r-fc (evaluate-formal-funflow-gate! (list u1 u2) policy: 'force-cold l1-store: l1 cas-dir: cas2)))
          (cf-assert-eq! "l2-hits-2" (.@ r-l2 l2-hits) 2)
          (cf-assert-eq! "l2-exec-0" (.@ r-l2 executed-count) 0)
          (cf-assert-eq! "ro-warm-admit" (.@ r-ro-warm admitted?) #t)
          (cf-assert-eq! "force-cold-exec-2" (.@ r-fc executed-count) 2)
          (cf-assert-eq! "force-cold-l1-0" (.@ r-fc l1-hits) 0))
        ;; Runner failure & exception & missing prover binary
        (let* ((u-fail (%make-unit 'uf 'lean/Fail f1 (lambda (_u) #f)))
               (u-exn  (%make-unit 'ux 'lean/Exn  f1 (lambda (_u) (error "runner-boom"))))
               (u-bin  (.cc FormalProofUnitBase. unit-id: 'ub node-id: 'lean/NoBin proof-files: (list f1)
                            tool-exe-ovr: "/nonexistent/prover-bin-xyz" tool-ver-ovr: "none" runner-fn: #f))
               (fc0    (tile-formal-cas-fault-count))
               (rf     (evaluate-formal-funflow-gate! (list u-fail) policy: 'force-cold l1-store: l1 cas-dir: cas2))
               (rx     (evaluate-formal-funflow-gate! (list u-exn)  policy: 'force-cold l1-store: l1 cas-dir: cas2))
               (rb     (evaluate-formal-funflow-gate! (list u-bin)  policy: 'force-cold l1-store: l1 cas-dir: cas2))
               (rp     (evaluate-formal-funflow-gate! (list u1)     policy: 'cas-skip-unchanged l1-store: l1 cas-dir: cas2 premise-bridge: (lambda () #f))))
          (cf-assert-eq! "runner-fail-reason" (.@ rf reason) 'formal-proof-failed)
          (cf-assert-eq! "runner-exn-reason" (.@ rx reason) 'formal-proof-failed)
          (cf-assert-true! "runner-exn-fault-counted" (fx> (tile-formal-cas-fault-count) fc0))
          (cf-assert-eq! "missing-bin-reason" (.@ rb reason) 'prover-binary-missing)
          (cf-assert-eq! "premise-false-reason" (.@ rp reason) 'premise-bridge-violated))
        ;; Default L1 telemetry & stats
        (let ((tel (make-tile-formal-l1-telemetry l1))
              (st  (tile-formal-l1-stats l1)))
          (cf-assert-true! "telemetry-ok" (and tel #t))
          (cf-assert-true! "stats-alist" (pair? st))))
      ;; Cleanup
      (delete-file-or-directory tmp #t)))

  properties:
  (list
    (cf-property 'unsafe-fp-always-rejected
      (gen-fixnum-range 0 5)
      (lambda (_spec idx)
        (let ((bad-fp (vector-ref '#("../a" "a/b" "sha256:../x" "" "bad space" "a\\b") idx)))
          (and (not (formal-cas-disk-hit? "/tmp" 'lean/X bad-fp))
               (cf-rejects-error? (lambda () (formal-cas-node-path "/tmp" bad-fp))))))
      trials: 24 seed: 31201))

  worker-setup: (lambda () #t)

  worker-step!:
  (lambda (_ctx tid iter)
    (let* ((hex (string-append "sha256:t" (number->string tid) "i" (number->string iter)))
           (p   (formal-cas-node-path "/tmp/cf-cas" hex)))
      (cf-assert-true! "conc-path-valid" (string? p))
      (cf-assert-eq! "conc-traversal-blocked" (formal-cas-disk-hit? "/tmp/cf-cas" 'lean/C "../escape") #f)
      (cf-assert-true! "conc-default-l1-ok" (pair? (tile-formal-l1-stats)))))

  attack-check!:
  (lambda (final-st _doc)
    (let* ((dups (cf-jint (cf-jref final-st "duplicateIds")))
           (ptb  (cf-jref final-st "pathTraversalBlocked"))
           (u-emp (.cc FormalProofUnitBase. unit-id: 'ue node-id: 'lean/Emp proof-files: '() tool-ver-ovr: "v1" runner-fn: (lambda (_u) #t)))
           (r-emp (evaluate-formal-funflow-gate! (list u-emp) policy: 'cas-skip-unchanged cas-dir: "/tmp/cf-atk-cas"))
           (r-dup (evaluate-formal-funflow-gate! (list u-emp u-emp) policy: 'cas-skip-unchanged cas-dir: "/tmp/cf-atk-cas")))
      (and (or (fx> dups 0) (not ptb))
           (not (formal-cas-disk-hit? "/tmp/cf-atk-cas" 'lean/Emp "../etc/passwd"))
           (cf-rejects-error? (lambda () (formal-cas-node-path "/tmp/cf-atk-cas" "../etc/passwd")))
           (not (.@ r-emp admitted?))
           (not (.@ r-dup admitted?))))))

(def (main . args)
  (conformance-funflow-main! TileCrucibleFormalCasSpec. args))
