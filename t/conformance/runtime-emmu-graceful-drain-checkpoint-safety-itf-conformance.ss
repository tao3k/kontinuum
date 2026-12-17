;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `runtime/emmu-kv/graceful-drain-checkpoint.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/runtime/emmu-kv/graceful-drain-checkpoint)

(include "conformance-funflow-runner.ss")

(def (%mk-signed-ticket pid state src-ep tmin-ep sealed quar rem-s rem-h rem-w ddig mroot)
  (let* ((raw  (GracefulHandoffTicket
                 pid state src-ep tmin-ep sealed quar rem-s rem-h rem-w ddig mroot ""))
         (seal (graceful-drain-seal-ticket raw)))
    (GracefulHandoffTicket
      pid state src-ep tmin-ep sealed quar rem-s rem-h rem-w ddig mroot seal)))

(def (%rm-dir-safe! dir)
  (when (file-exists? dir)
    (for-each
      (lambda (f)
        (unless (or (string=? f ".") (string=? f ".."))
          (let ((p (string-append dir "/" f)))
            (when (file-exists? p) (delete-file p)))))
      (directory-files (list path: dir ignore-hidden: #f)))
    (delete-directory dir)))

(.def (RuntimeEmmuGracefulDrainCheckpointSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "runtime-emmu-graceful-drain-checkpoint-safety"
  source-path:          "runtime/emmu-kv/graceful-drain-checkpoint.ss"
  boundary-probe-id:    "runtime-emmu-graceful-drain-checkpoint-safety:bounds"
  concurrency-probe-id: "runtime-emmu-graceful-drain-checkpoint-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. Sealed state & capability flags
    (cf-assert-true!  "sealed"    (graceful-drain-checkpoint-sealed?))
    (cf-assert-eq!    "caps"      (graceful-drain-checkpoint-caps) 31)
    (cf-assert-true!  "has-gdc"   (emmu-has-graceful-drain-checkpoint?))
    (cf-assert-true!  "st-act"    (graceful-drain-state-valid? 'active))
    (cf-assert-true!  "st-drn"    (graceful-drain-state-valid? 'draining))
    (cf-assert-true!  "st-sld"    (graceful-drain-state-valid? 'sealed))
    (cf-assert-true!  "st-stp"    (graceful-drain-state-valid? 'stopped))
    (cf-assert-false! "st-bad"    (graceful-drain-state-valid? 'bogus))
    (cf-assert-false! "st-str"    (graceful-drain-state-valid? "active"))

    ;; 2. Directory digest fail-closed on empty/non-string & deterministic nonzero
    (let ((d1 (graceful-drain-directory-digest "/tmp/gdc-dir-a"))
          (d2 (graceful-drain-directory-digest "/tmp/gdc-dir-b")))
      (cf-assert-true! "ddig-pos"  (> d1 0))
      (cf-assert-eq!   "ddig-det"  d1 (graceful-drain-directory-digest "/tmp/gdc-dir-a"))
      (cf-assert-true! "ddig-diff" (not (= d1 d2))))
    (cf-assert-true! "ddig-empty"
      (cf-rejects-error? (lambda () (graceful-drain-directory-digest ""))))
    (cf-assert-true! "ddig-false"
      (cf-rejects-error? (lambda () (graceful-drain-directory-digest #f))))
    (cf-assert-true! "acq-empty"
      (cf-rejects-error? (lambda () (acquire-graceful-drain-coordinator! ""))))

    ;; 3. Signed ticket seal verification & boundary rejections (incl. negative epoch/pid/counts)
    (let* ((ddig (graceful-drain-directory-digest "/tmp/gdc-dir-a"))
           (good (%mk-signed-ticket 42 'sealed 2 3 2 1 0 0 0 ddig 9001)))
      (let-values (((ok? st http) (graceful-drain-verify-ticket-seal-pure good)))
        (cf-assert-true! "seal-ok" ok?)
        (cf-assert-eq!   "seal-st" st 'ok)
        (cf-assert-eq!   "seal-hp" http 200))
      (let-values (((ok? st http)
                    (graceful-drain-verify-ticket-pure good #t 3 ddig 2
                      actual-merkle-root: 9001 actual-quarantined-count: 1)))
        (cf-assert-true! "ver-ok" ok?)
        (cf-assert-eq!   "ver-st" st 'ok)
        (cf-assert-eq!   "ver-hp" http 200))
      ;; Tampered seal, non-sealed, leaked handles, pid<=0, sealed<0, quar<0, quar>sealed, src-ep<=0, tmin<=src
      (let ((bad-seal (GracefulHandoffTicket 42 'sealed 2 3 2 1 0 0 0 ddig 9001 (make-string 64 #\0))))
        (let-values (((ok? st http) (graceful-drain-verify-ticket-seal-pure bad-seal)))
          (cf-assert-false! "bad-seal" ok?) (cf-assert-eq! "bad-seal-st" st 'seal-mismatch) (cf-assert-eq! "bad-seal-hp" http 422)))
      (let ((bad-hex (GracefulHandoffTicket 42 'sealed 2 3 2 1 0 0 0 ddig 9001 "not-hex")))
        (let-values (((ok? st _h) (graceful-drain-verify-ticket-seal-pure bad-hex)))
          (cf-assert-false! "bad-hex" ok?) (cf-assert-eq! "bad-hex-st" st 'seal-mismatch)))
      (let ((not-sealed (%mk-signed-ticket 42 'draining 2 3 2 1 0 0 0 ddig 9001)))
        (let-values (((ok? st _h) (graceful-drain-verify-ticket-seal-pure not-sealed)))
          (cf-assert-false! "not-sld" ok?) (cf-assert-eq! "not-sld-st" st 'state-not-sealed)))
      (let ((leaked (%mk-signed-ticket 42 'sealed 2 3 2 1 1 0 0 ddig 9001)))
        (let-values (((ok? st _h) (graceful-drain-verify-ticket-seal-pure leaked)))
          (cf-assert-false! "leaked" ok?) (cf-assert-eq! "leaked-st" st 'leaked-handles)))
      (let ((bad-pid (%mk-signed-ticket 0 'sealed 2 3 2 1 0 0 0 ddig 9001)))
        (let-values (((ok? st _h) (graceful-drain-verify-ticket-seal-pure bad-pid)))
          (cf-assert-false! "pid-0" ok?) (cf-assert-eq! "pid-0-st" st 'invalid)))
      (let ((bad-quar (%mk-signed-ticket 42 'sealed 2 3 1 2 0 0 0 ddig 9001)))
        (let-values (((ok? st _h) (graceful-drain-verify-ticket-seal-pure bad-quar)))
          (cf-assert-false! "quar-gt" ok?) (cf-assert-eq! "quar-gt-st" st 'invalid)))
      (let ((neg-ep (%mk-signed-ticket 42 'sealed -1 1 2 1 0 0 0 ddig 9001)))
        (let-values (((ok? st _h) (graceful-drain-verify-ticket-seal-pure neg-ep)))
          (cf-assert-false! "neg-ep" ok?) (cf-assert-eq! "neg-ep-st" st 'stale-epoch)))
      (let ((eq-ep (%mk-signed-ticket 42 'sealed 3 3 2 1 0 0 0 ddig 9001)))
        (let-values (((ok? st _h) (graceful-drain-verify-ticket-seal-pure eq-ep)))
          (cf-assert-false! "eq-ep" ok?) (cf-assert-eq! "eq-ep-st" st 'stale-epoch)))
      ;; Full handoff verification rejections
      (let-values (((ok? st _h) (graceful-drain-verify-ticket-pure good #t 3 (+ ddig 1) 2)))
        (cf-assert-false! "dir-mis" ok?) (cf-assert-eq! "dir-mis-st" st 'dir-mismatch))
      (let-values (((ok? st _h) (graceful-drain-verify-ticket-pure good #f 3 ddig 2)))
        (cf-assert-false! "no-lock" ok?) (cf-assert-eq! "no-lock-st" st 'stale-epoch))
      (let-values (((ok? st _h) (graceful-drain-verify-ticket-pure good #t 2 ddig 2)))
        (cf-assert-false! "low-ep" ok?) (cf-assert-eq! "low-ep-st" st 'stale-epoch))
      (let-values (((ok? st _h) (graceful-drain-verify-ticket-pure good #t 3 ddig 1)))
        (cf-assert-false! "low-reh" ok?) (cf-assert-eq! "low-reh-st" st 'unsealed-sessions))
      (let-values (((ok? st _h) (graceful-drain-verify-ticket-pure good #t 3 ddig 2 actual-merkle-root: 9002)))
        (cf-assert-false! "mroot" ok?) (cf-assert-eq! "mroot-st" st 'merkle-mismatch))
      (let-values (((ok? st _h) (graceful-drain-verify-ticket-pure good #t 3 ddig 2 actual-quarantined-count: 0)))
        (cf-assert-false! "quar-mis" ok?) (cf-assert-eq! "quar-mis-st" st 'quarantine-mismatch))

      ;; 4. Hash serialization & safe bounded deserialization (no arbitrary symbol interning)
      (let* ((h  (handoff-ticket->hash good))
             (rt (hash->handoff-ticket h)))
        (cf-assert-true! "rt-is"  (GracefulHandoffTicket? rt))
        (cf-assert-eq!   "rt-st"  (GracefulHandoffTicket-source-drain-state rt) 'sealed)
        (cf-assert-eq!   "rt-ep"  (GracefulHandoffTicket-source-fence-epoch rt) 2)
        (cf-assert-eq!   "rt-dig" (GracefulHandoffTicket-directory-digest rt) ddig)
        (hash-put! h "source_drain_state" "bogus-uninterned-state")
        (cf-assert-eq! "rt-bogus-str" (GracefulHandoffTicket-source-drain-state (hash->handoff-ticket h)) 'stopped)
        (hash-put! h "source_drain_state" 0)
        (cf-assert-eq! "rt-code-0" (GracefulHandoffTicket-source-drain-state (hash->handoff-ticket h)) 'active)
        (hash-put! h "source_drain_state" 99)
        (cf-assert-eq! "rt-code-99" (GracefulHandoffTicket-source-drain-state (hash->handoff-ticket h)) 'stopped)
        (cf-assert-false! "rt-non-hash" (hash->handoff-ticket 'not-a-hash))))

    ;; 5. Live flock coordinator acquire, admission, leave clamp, release & monotonic re-acquire
    (let ((dir (string-append "/tmp/gdc-w61-" (number->string (##os-getpid)))))
      (try
        (%rm-dir-safe! dir)
        (let-values (((ok1 c1 coord1) (acquire-graceful-drain-coordinator! dir)))
          (cf-assert-true! "acq1-ok" ok1)
          (cf-assert-eq!   "acq1-c"  c1 200)
          (cf-assert-true! "acq1-lk" (GracefulDrainCoordinator-lock-held? coord1))
          (cf-assert-eq!   "acq1-ep" (GracefulDrainCoordinator-writer-fence-epoch coord1) 1)
          (cf-assert-true! "fw-ok"   (graceful-drain-allow-fenced-write? coord1))
          (let-values (((aok ah _ar) (graceful-drain-admit-request! coord1 #t)))
            (cf-assert-true! "adm-ok" aok) (cf-assert-eq! "adm-h" ah 200))
          (let-values (((sok sh _sr) (graceful-drain-admit-request! coord1 #f req-fence-epoch: 99)))
            (cf-assert-false! "adm-stale" sok) (cf-assert-eq! "adm-stale-h" sh 409))
          (cf-assert-eq! "leave-0"  (graceful-drain-leave-request! coord1) 0)
          (cf-assert-eq! "leave-cl" (graceful-drain-leave-request! coord1) 0)
          (let ((tel (graceful-drain-telemetry coord1)))
            (cf-assert-eq! "tel-ep" (cdr (assq 'writer-fence-epoch tel)) 1)
            (cf-assert-eq! "tel-sr" (cdr (assq 'rejected-stale-epoch-count tel)) 1))
          (cf-assert-true! "rel1" (release-graceful-drain-coordinator! coord1))
          (cf-assert-false! "rel1-lk" (GracefulDrainCoordinator-lock-held? coord1))
          (cf-assert-false! "fw-rel"  (graceful-drain-allow-fenced-write? coord1))
          (let-values (((lok lh _lr) (graceful-drain-admit-request! coord1 #t)))
            (cf-assert-false! "adm-nolock" lok) (cf-assert-eq! "adm-nolock-h" lh 409)))
        ;; Monotonic fence epoch increment on second acquire
        (let-values (((ok2 _c2 coord2) (acquire-graceful-drain-coordinator! dir)))
          (cf-assert-true! "acq2-ok" ok2)
          (cf-assert-eq!   "acq2-ep" (GracefulDrainCoordinator-writer-fence-epoch coord2) 2)
          (release-graceful-drain-coordinator! coord2))
        (finally (%rm-dir-safe! dir)))))

  worker-step!:
  (lambda (_ctx wid iter)
    (let* ((dir  (string-append "/tmp/gdc-p8-" (number->string wid)))
           (ddig (graceful-drain-directory-digest dir))
           (ep   (fx+ 1 (fxmodulo (fx+ wid iter) 16)))
           (tkt  (%mk-signed-ticket (fx+ 10 wid) 'sealed ep (fx+ ep 1) 2 1 0 0 0 ddig 777)))
      (cf-assert-true! "p8-sealed" (graceful-drain-checkpoint-sealed?))
      (let-values (((ok? st _h) (graceful-drain-verify-ticket-seal-pure tkt)))
        (cf-assert-true! "p8-tkt-ok" ok?)
        (cf-assert-eq!   "p8-tkt-st" st 'ok))))

  check-state!:
  (lambda (st tag)
    (let ((cnt   (cf-state-int  st "drainStateCount"))
          (bad?  (cf-state-bool st "negEpochOrForgedSealAdmitted"))
          (seal? (cf-state-bool st "drainCheckpointSealed"))
          (uns?  (cf-state-bool st "unsafeObserved")))
      (cf-assert-eq!    (string-append tag ":states") cnt 4)
      (cf-assert-false! (string-append tag ":no-bad") bad?)
      (cf-assert-true!  (string-append tag ":sealed") (and seal? (graceful-drain-checkpoint-sealed?)))
      (cf-assert-false! (string-append tag ":no-unsafe") uns?))))

(def (main . args)
  (conformance-funflow-main! RuntimeEmmuGracefulDrainCheckpointSafetySpec. args))
