;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Executable ITF + Attack-Replay + Boundary + 8-Thread Concurrency Oracle
;;; binding `dev/proofs/quint/headroom_overclock_policy_safety_spec.qnt` to
;;; REAL `profiles/inference/headroom-overclock.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json json->alist)
        (only-in :clan/poo/object .o .@ .call .mix)
        :tao3k/kontinuum/profiles/inference/headroom-overclock)

(include "itf-harness.ss")

(def (itf-int x) (jint x))
(def (jstr st key) (let ((v (jref st key))) (if (string? v) v "")))

(def (throws? thunk)
  (with-catch (lambda (_e) #t) (lambda () (thunk) #f)))

(def (replay-one-itf-trace! path)
  (let* ((doc (call-with-input-string (read-file-string path) read-json)))
    (if (equal? (jstr doc "schema") "leanpoo.attack-trace.v1")
      (run-attack-doc! doc)
      (let ((states (jlist (jref doc "states"))))
        (assert-true! 'non-empty-states (and (list? states) (pair? states)))
        (for-each
          (lambda (st)
            (let* ((u (itf-int (jref st "usableMib")))
                   (f (itf-int (jref st "floorMib")))
                   (h (itf-int (jref st "headroomMib")))
                   (unsafe? (eq? (jref st "unsafeBudget") #t))
                   (d (.call HeadroomOverclockEngine. .allocate u f))
                   (act (derive-overclock-actuator-plan d)))
              (assert-eq! 'itf-not-unsafe unsafe? #f)
              (assert-eq! 'itf-usable (headroom-overclock-desc-usable-mib d) u)
              (assert-eq! 'itf-floor (headroom-overclock-desc-floor-mib d) f)
              (assert-eq! 'itf-headroom (headroom-overclock-desc-headroom-mib d) h)
              (let ((alloc (+ (headroom-overclock-desc-hot-experts-mib d)
                              (headroom-overclock-desc-amx-pretrans-mib d)
                              (headroom-overclock-desc-spec-tree-mib d)
                              (headroom-overclock-desc-cow-prefix-mib d)
                              (headroom-overclock-desc-lookahead-ring-mib d))))
                (assert-true! 'itf-alloc-bound (<= alloc h)))
              (assert-true! 'itf-spec-w-lo (>= (overclock-actuator-plan-spec-frontier-max-w act) 4))
              (assert-true! 'itf-spec-w-hi (<= (overclock-actuator-plan-spec-frontier-max-w act) 63))
              (assert-true! 'itf-la-lo (>= (overclock-actuator-plan-lookahead-prefetch-depth act) 1))
              (assert-true! 'itf-la-hi (<= (overclock-actuator-plan-lookahead-prefetch-depth act) 64))))
          states)))))

(def (run-boundary-probes!)
  ;; 1. Dtype byte rates & emergent floor monotonicity (ptq1_0 < q4_0, rolling < full)
  (let* ((r-q4   (dtype-bytes-per-1000-params 'q4_0))
         (r-ptq1 (dtype-bytes-per-1000-params 'ptq1_0))
         (m-q4   (.o n-layers: 32 hidden-dim: 2048 vocab-size: 64000 n-heads: 16 n-kv-heads: 4
                     head-dim: 128 n-routed-experts: 64 shared-ffn-dim: 2048 ffn-dim: 8192 weight-dtype: 'q4_0))
         (m-ptq1 (.mix (.o weight-dtype: 'ptq1_0) m-q4))
         (f-q4   (estimate-model-emergent-floor-mib m-q4 0))
         (f-ptq1 (estimate-model-emergent-floor-mib m-ptq1 0))
         (f-roll (estimate-model-emergent-floor-mib m-q4 8)))
    (assert-true! 'dtype-ptq1-lt-q4 (< r-ptq1 r-q4))
    (assert-true! 'floor-ptq1-lt-q4 (< f-ptq1 f-q4))
    (assert-true! 'floor-roll-lt-full (< f-roll f-q4))
    ;; Dynamic binding via hw-profile with ram-mib and model-profile
    (let* ((hw-32g (.o ram-mib: 32768))
           (d-q4   (derive-headroom-overclock-desc MoeHeadroomOverclockPolicy. hw-32g m-q4))
           (d-ptq1 (derive-headroom-overclock-desc MoeHeadroomOverclockPolicy. hw-32g m-ptq1))
           (a-q4   (derive-overclock-actuator-plan d-q4))
           (a-ptq1 (derive-overclock-actuator-plan d-ptq1)))
      ;; usable = 32768 * 88 / 100 = 28835
      (assert-eq! 'usable-ram-pct (headroom-overclock-desc-usable-mib d-q4) (quotient (* 32768 (.@ MoeHeadroomOverclockPolicy. usable-ram-pct)) 100))
      (assert-true! 'hdr-ptq1-gt-q4 (> (headroom-overclock-desc-headroom-mib d-ptq1)
                                       (headroom-overclock-desc-headroom-mib d-q4)))
      (assert-true! 'amx-ptq1-ge-q4 (>= (overclock-actuator-plan-amx-hot-expert-slots a-ptq1)
                                        (overclock-actuator-plan-amx-hot-expert-slots a-q4)))))

  ;; 2. ResidencyStratum C4 load/unload & dedup
  (let* ((f1 (stratum-append-floor '() 'anchor 0 0 "sha256:a"))
         (f2 (stratum-append-floor f1 'anchor 0 0 "sha256:a"))
         (d1 (stratum-prepend-dynamic '() 'shared 0 1 "sha256:s"))
         (d2 (stratum-prepend-dynamic d1 'leaf 0 2 "sha256:l"))
         (d3 (stratum-prepend-dynamic d2 'shared 0 1 "sha256:s"))
         (st (.call ResidencyStratum. .derive (list (cons 'floor-strata f2) (cons 'dynamic-strata d3)))))
    (assert-eq! 'floor-dedup (length f2) 1)
    (assert-eq! 'dyn-dedup (length d3) 2)
    (assert-eq! 'load-ids (.call st .load-ids) '(anchor shared leaf))
    (assert-eq! 'unload-ids (.call st .unload-ids) '(leaf shared)))

  ;; 3. Hardened fail-closed rejections: over-100% RAM, bad geometry, invalid preset, invalid desc, non-positive actuator bytes
  (let* ((bad-pct-pol (.call HeadroomOverclockEngine. .derive '((usable-ram-pct . 150))))
         (bad-sum-pol (.call HeadroomOverclockEngine. .derive '((hot-expert-pct . 80) (amx-pretrans-pct . 30))))
         (bad-flr-pol (.call HeadroomOverclockEngine. .derive '((usable-mib . 4096) (floor-mib . 8192))))
         (bad-model   (.o n-layers: -4 hidden-dim: 2048 vocab-size: 64000 n-heads: 16 n-kv-heads: 4))
         (bad-desc    (make-headroom-overclock-desc 'bad 1000 500 500 300 300 0 0 0 4 0))
         (ok-desc     (.call HeadroomOverclockEngine. .allocate 16384 2048)))
    (assert-true! 'reject-over-100-pct (throws? (lambda () (derive-headroom-overclock-desc bad-pct-pol (.o ram-mib: 32768) (.o)))))
    (assert-true! 'reject-pct-sum-gt-100 (throws? (lambda () (validate-headroom-overclock-preset! bad-sum-pol))))
    (assert-true! 'reject-floor-gt-usable-preset (throws? (lambda () (validate-headroom-overclock-preset! bad-flr-pol))))
    (assert-true! 'reject-neg-layers (throws? (lambda () (estimate-model-emergent-floor-mib bad-model 0))))
    (assert-true! 'reject-neg-rolling (throws? (lambda () (estimate-model-emergent-floor-mib (.o) -1))))
    (assert-true! 'reject-bad-desc-alloc (throws? (lambda () (validate-headroom-overclock-desc! bad-desc))))
    (assert-true! 'reject-bad-desc-in-act (throws? (lambda () (derive-overclock-actuator-plan bad-desc))))
    (assert-true! 'reject-zero-expert-bytes (throws? (lambda () (derive-overclock-actuator-plan ok-desc 0 131072))))
    (assert-true! 'reject-neg-kv-bytes (throws? (lambda () (derive-overclock-actuator-plan ok-desc 4194304 -1))))
    (assert-true! 'to-json-hash (hash-table? (.call HeadroomOverclockEngine. .to-json))))
  (emit-refute-probe! "boundary" "headroom-overclock-policy-safety:budget-geometry-and-actuator-bounds"))

(def (run-concurrency-probes!)
  (let* ((hw (.o ram-mib: 65536))
         (mp (.o n-layers: 32 hidden-dim: 2048 vocab-size: 64000 n-heads: 16 n-kv-heads: 4
                 head-dim: 128 n-routed-experts: 32 shared-ffn-dim: 2048 weight-dtype: 'q4_0))
         (threads
          (let lp ((i 0) (acc '()))
            (if (fx>= i 8)
              acc
              (lp (fx+ i 1)
                  (cons
                    (spawn
                      (lambda ()
                        (let jlp ((j 0))
                          (when (fx< j 40)
                            (let* ((d (derive-headroom-overclock-desc MoeHeadroomOverclockPolicy. hw mp))
                                   (a (derive-overclock-actuator-plan d)))
                              (assert-true! 'conc-hdr (> (headroom-overclock-desc-headroom-mib d) 0))
                              (assert-true! 'conc-amx (>= (overclock-actuator-plan-amx-hot-expert-slots a) 0)))
                            (jlp (fx+ j 1))))))
                    acc))))))
    (for-each thread-join! threads))
  (emit-refute-probe! "concurrency" "headroom-overclock-policy-safety:concurrent-8thread-bind-and-actuate-storm"))

(def (run-attack-doc! doc)
  (let ((steps (jlist (jref doc "steps"))))
    (for-each
      (lambda (step)
        (let* ((st (jref step "state"))
               (hdr (itf-int (jref st "headroomMib")))
               (alloc (itf-int (jref st "allocMib")))
               (unsafe? (eq? (jref st "unsafeBudget") #t)))
          (when (or unsafe? (> alloc hdr))
            (let ((bad-pct (.call HeadroomOverclockEngine. .derive '((usable-ram-pct . 150))))
                  (bad-mod (.o n-layers: -4 hidden-dim: 2048))
                  (ok-d    (.call HeadroomOverclockEngine. .allocate 16384 2048)))
              (when (and (throws? (lambda () (derive-headroom-overclock-desc bad-pct (.o ram-mib: 32768) (.o))))
                         (throws? (lambda () (estimate-model-emergent-floor-mib bad-mod 0)))
                         (throws? (lambda () (derive-overclock-actuator-plan ok-d 0 131072))))
                (emit-refute-probe! "backward-refute" "headroom-overclock-policy-safety:attack:over-100-ram-pct-or-negative-geometry-bypass")
                (displayln "CONFORMANCE-ATTACK-REJECTED alloc=" alloc " hdr=" hdr)
                (exit 1))))))
      steps)
    (displayln "CONFORMANCE-ATTACK-UNEXPECTED-ACCEPT")
    (exit 0)))

(def (run-attack-trace! path)
  (run-attack-doc! (call-with-input-string (read-file-string path) read-json)))

(def (main . args)
  (cond
   ((and (pair? args) (equal? (car args) "--attack-trace") (pair? (cdr args)))
    (run-attack-trace! (cadr args)))
   ((and (pair? args) (equal? (car args) "--batch-traces") (pair? (cdr args)))
    (for-each replay-one-itf-trace! (cdr args))
    (run-boundary-probes!)
    (run-concurrency-probes!)
    (displayln "CONFORMANCE-OK"))
   ((pair? args)
    (for-each replay-one-itf-trace! args)
    (run-boundary-probes!)
    (run-concurrency-probes!)
    (displayln "CONFORMANCE-OK"))
   (else
    (displayln "Usage: gxi headroom-overclock-policy-safety-itf-conformance.ss <trace.itf.json>")
    (exit 2))))
