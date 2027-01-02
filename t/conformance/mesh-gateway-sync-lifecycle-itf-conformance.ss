;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Executable ITF differential conformance oracle bridging Quint specification
;;; `dev/proofs/quint/mesh_gateway_sync_lifecycle_spec.qnt` directly to the REAL
;;; production Gerbil modules:
;;;   - `server/http-plane/features/cluster-gateway/mesh-gateway-state.ss`
;;;   - `server/http-plane/features/cluster-gateway/mesh-gateway-codec.ss`

(import (only-in :std/encoding/json/util read-json json->alist)
        :std/misc/ports
        :std/sync/atomic
        :std/sync/completion
        (only-in :clan/poo/object .o)
        (only-in :tao3k/kontinuum/runtime/concurrency/features/adaptive-actor-supervisor/actor-types
                 make-completion-fifo-gate)
        (only-in :tao3k/kontinuum/runtime/config/dynamic-config
                 make-dynamic-config-runtime)
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-gateway-codec
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-gateway-state)

(include "itf-harness.ss")

(def (replay-itf-trace! path)
  (let* ((states  (read-itf-states path))
         (gw-ctrl (new-mesh-gateway-ctrl
                    max-conns: 4
                    init-phys-mb: 200
                    init-mtl-mb: 0
                    init-headroom-mb: 8192
                    init-resident-mb: 200))
         (gw      (.o gpu-mutex: (make-completion-fifo-gate 'itf-gw-gpu)
                      ctrl: gw-ctrl)))
    (let lp ((rest states) (prev #f) (idx 0))
      (when (pair? rest)
        (let* ((cur    (car rest))
               (ph     (jint (jref cur "phase")))
               (ac     (jint (jref cur "activeConns")))
               (rc     (jint (jref cur "rejectedConns")))
               (lf     (jint (jref cur "lockFaults")))
               (cc     (jint (jref cur "closeCount")))
               (tot    (jint (jref cur "totalRequests")))
               (sq     (jint (jref cur "servedQwen")))
               (sg     (jint (jref cur "servedGemma")))
               (mr     (jint (jref cur "modelReloads")))
               (pphys  (jint (jref cur "peakPhysMb")))
               (mhr    (jint (jref cur "minHeadroomMb"))))
          (when prev
            (let* ((p-ph  (jint (jref prev "phase")))
                   (p-ac  (jint (jref prev "activeConns")))
                   (p-rc  (jint (jref prev "rejectedConns")))
                   (p-lf  (jint (jref prev "lockFaults")))
                   (p-sq  (jint (jref prev "servedQwen")))
                   (p-sg  (jint (jref prev "servedGemma"))))
              (cond
               ((and (= p-ph 0) (= ph 1))
                (assert-eq! 'begin-start (mesh-gateway-try-begin-start! gw-ctrl) #t))
               ((and (= p-ph 1) (= ph 2))
                (assert-eq! 'finish-start (mesh-gateway-finish-start! gw-ctrl) #t))
               ((and (= p-ph 1) (= ph 0))
                (assert-eq! 'abort-start (mesh-gateway-abort-start! gw-ctrl) #t))
               ((and (= p-ph 2) (= ph 3))
                (assert-eq! 'begin-stop (mesh-gateway-try-begin-stop! gw-ctrl) #t))
               ((and (= p-ph 3) (= ph 0))
                (assert-eq! 'finish-stop (mesh-gateway-finish-stop! gw-ctrl) #t))
               ((and (not (= p-ph 4)) (= ph 4))
                (assert-eq! 'begin-close (mesh-gateway-try-begin-close! gw-ctrl) #t))
               ((= ac (+ p-ac 1))
                (assert-eq! 'enter-conn-ok (mesh-gateway-try-enter-conn! gw-ctrl) #t))
               ((= rc (+ p-rc 1))
                (assert-eq! 'enter-conn-reject (mesh-gateway-try-enter-conn! gw-ctrl) #f))
               ((= ac (- p-ac 1))
                (mesh-gateway-leave-conn! gw-ctrl))
               ((= lf (+ p-lf 1))
                (let ((caught?
                        (with-catch
                          (lambda (e) (and (Error? e) (equal? (Error-message e) "emmu-fault")))
                          (lambda () (mesh-gateway-with-gpu-lock gw (lambda () (error "emmu-fault"))) #f))))
                  (assert-eq! 'gpu-lock-fault-caught caught? #t)))
               ((= sq (+ p-sq 1))
                (mesh-gateway-record-inference-stats! gw-ctrl #t 4 #t #f 260 64 7200 260 0 0 #t 100))
               ((= sg (+ p-sg 1))
                (mesh-gateway-record-inference-stats! gw-ctrl #f 4 #f #t 310 64 6800 310 0 0 #t 120))
               (else (void)))))
          (let ((snap (mesh-gateway-stats-snapshot gw-ctrl)))
            (assert-eq! 'phase (mesh-gateway-phase gw-ctrl) ph)
            (assert-eq! 'active-conns (mesh-gateway-active-conns gw-ctrl) ac)
            (assert-eq! 'rejected-conns (mesh-gateway-rejected-conns gw-ctrl) rc)
            (assert-eq! 'close-count (mesh-gateway-close-count gw-ctrl) cc)
            (assert-eq! 'lock-faults (mesh-gateway-gpu-lock-faults gw-ctrl) lf)
            (assert-eq! 'lock-inflight-zero (mesh-gateway-gpu-lock-inflight gw-ctrl) 0)
            (assert-eq! 'total-requests (mesh-gateway-stats-snap-total-requests snap) tot)
            (assert-eq! 'served-qwen (mesh-gateway-stats-snap-served-qwen snap) sq)
            (assert-eq! 'served-gemma (mesh-gateway-stats-snap-served-gemma snap) sg)
            (assert-eq! 'model-reloads (mesh-gateway-stats-snap-model-reloads snap) mr)
            (assert-eq! 'peak-phys-mb (mesh-gateway-stats-snap-peak-phys-mb snap) pphys)
            (assert-eq! 'min-headroom-mb (mesh-gateway-stats-snap-min-headroom-mb snap) mhr)
            (assert-eq! 'no-bad-verdict (jint (jref cur "badVerdictAdmitted")) 0)
            (assert-eq! 'no-partial-leaks (jint (jref cur "partialInitLeaks")) 0))
          (lp (cdr rest) cur (+ idx 1)))))))

(def (run-adversarial-probes!)
  ;; Probe 1 (boundary): max-conns guard, codec control-char/empty validation,
  ;; dynamic-config monotonic sync, and reverse-order unwind isolation
  (let ((c-neg (new-mesh-gateway-ctrl max-conns: -1))
        (c-pos (new-mesh-gateway-ctrl max-conns: 4)))
    (assert-eq! 'neg-max-conns-default (mesh-gateway-max-conns c-neg) +mesh-gateway-default-max-conns+)
    (assert-eq! 'pos-max-conns-kept (mesh-gateway-max-conns c-pos) 4))
  (assert-eq! 'id-safe-valid (mesh-gateway-id-safe? "qwen-3.5-4b") #t)
  (assert-eq! 'id-safe-empty (mesh-gateway-id-safe? "") #f)
  (assert-eq! 'id-safe-crlf (mesh-gateway-id-safe? (string-append "bad" (string (integer->char 10)) "id")) #f)
  (assert-eq! 'id-safe-del (mesh-gateway-id-safe? (string-append "bad" (string (integer->char 127)) "id")) #f)
  (assert-eq! 'prompt-valid (mesh-gateway-prompt-within-limit? "hello world") #t)
  (assert-eq! 'prompt-nul-reject (mesh-gateway-prompt-within-limit? (string-append "a" (string (integer->char 0)) "b")) #f)
  (assert-eq! 'verdict-absorb (mesh-gateway-verdict-valid? "absorb") #t)
  (assert-eq! 'verdict-reject (mesh-gateway-verdict-valid? "reject") #t)
  (assert-eq! 'verdict-bad (mesh-gateway-verdict-valid? "invalid") #f)
  (let ((order '()))
    (assert-eq! 'unwind-fault-isolated
      (mesh-gateway-unwind-resources!
        (list (lambda () (set! order (cons 'a order)))
              (lambda () (error "cleanup-boom"))
              (lambda () (set! order (cons 'b order)))))
      2)
    (assert-eq! 'unwind-order order '(b a)))
  ;; Dynamic config monotonic sync guard (`fx<= cur-gen old-gen`)
  (let* ((rt   (make-dynamic-config-runtime))
         (ctrl (new-mesh-gateway-ctrl max-conns: 4)))
    (assert-eq! 'dyn-attach-ok (mesh-gateway-attach-dynamic-config! ctrl rt) #t)
    (let ((g1 (mesh-gateway-dynamic-config-gen ctrl))
          (s1 (mesh-gateway-dynamic-config-syncs ctrl)))
      (assert-true! 'dyn-synced-once (>= s1 1))
      (assert-eq! 'dyn-repeat-sync-noop (mesh-gateway-sync-dynamic-config! ctrl) #f)
      (assert-eq! 'dyn-gen-unchanged (mesh-gateway-dynamic-config-gen ctrl) g1)
      (assert-eq! 'dyn-syncs-unchanged (mesh-gateway-dynamic-config-syncs ctrl) s1)))
  ;; Deterministic connection admission cap guard (`cur >= cap` rejects, `cur < cap` admits)
  (let ((c-cap (new-mesh-gateway-ctrl max-conns: 2)))
    (assert-eq! 'cap-begin-start (mesh-gateway-try-begin-start! c-cap) #t)
    (assert-eq! 'cap-finish-start (mesh-gateway-finish-start! c-cap) #t)
    (assert-eq! 'cap-enter-1 (mesh-gateway-try-enter-conn! c-cap) #t)
    (assert-eq! 'cap-enter-2 (mesh-gateway-try-enter-conn! c-cap) #t)
    (assert-eq! 'cap-enter-3-rejected (mesh-gateway-try-enter-conn! c-cap) #f)
    (assert-eq! 'cap-active-2 (mesh-gateway-active-conns c-cap) 2)
    (assert-eq! 'cap-rejected-1 (mesh-gateway-rejected-conns c-cap) 1)
    (mesh-gateway-leave-conn! c-cap)
    (mesh-gateway-leave-conn! c-cap)
    (assert-eq! 'cap-active-0 (mesh-gateway-active-conns c-cap) 0))
  ;; Codec early-layer override boundary guard (`0 < override-early <= layers` kept, `> layers` clamped to 3/5)
  (let* ((prof (.o profile-id: 'test-model family: 'test n-layers: 20
                   vocab-size: 32000 hidden-dim: 1024))
         (sp-ok (mesh-gateway-resolve-model-spec prof early-layer: 4))
         (sp-hi (mesh-gateway-resolve-model-spec prof early-layer: 25)))
    (assert-true! 'spec-early-ok-valid (mesh-gateway-model-spec? sp-ok))
    (assert-eq! 'spec-early-override-kept (mesh-gateway-model-spec-early-layer sp-ok) 4)
    (assert-true! 'spec-early-hi-valid (mesh-gateway-model-spec? sp-hi))
    (assert-eq! 'spec-early-overflow-fallback (mesh-gateway-model-spec-early-layer sp-hi) 12))
  (emit-refute-probe! "boundary" "mesh-gateway-sync-lifecycle:codec-validation-dynamic-config-sync-and-unwind")

  ;; Probe 2 (concurrency): 4 concurrent threads racing conn admit/leave, stats snapshots,
  ;; dynamic-config sync, and exact-once terminal close
  (let* ((rt      (make-dynamic-config-runtime))
         (gw-ctrl (new-mesh-gateway-ctrl max-conns: 4 init-phys-mb: 200 init-headroom-mb: 8192))
         (gw      (.o gpu-mutex: (make-completion-fifo-gate 'itf-conc-gpu) ctrl: gw-ctrl)))
    (mesh-gateway-attach-dynamic-config! gw-ctrl rt)
    (assert-eq! 'conc-start-1 (mesh-gateway-try-begin-start! gw-ctrl) #t)
    (assert-eq! 'conc-start-2 (mesh-gateway-finish-start! gw-ctrl) #t)
    (let ((ts (map (lambda (tid)
                     (spawn
                       (lambda ()
                         (let lp ((i 0))
                           (when (< i 40)
                             (when (mesh-gateway-try-enter-conn! gw-ctrl)
                               (mesh-gateway-record-inference-stats!
                                 gw-ctrl (= (modulo (+ tid i) 2) 0) 2 #t #f (+ 200 i) 10 (- 8000 i) 200 0 0 #t 50)
                               (mesh-gateway-record-sse-offlock-chunks! gw-ctrl 1)
                               (mesh-gateway-leave-conn! gw-ctrl))
                             (mesh-gateway-sync-dynamic-config! gw-ctrl)
                             (when (= i 30)
                               (mesh-gateway-try-begin-close! gw-ctrl))
                             (lp (+ i 1)))))))
                   '(0 1 2 3))))
      (for-each thread-join! ts)
      (assert-eq! 'conc-closed (mesh-gateway-closed? gw-ctrl) #t)
      (assert-eq! 'conc-close-exact-once (mesh-gateway-close-count gw-ctrl) 1)
      (assert-eq! 'conc-active-zero (mesh-gateway-active-conns gw-ctrl) 0)
      (assert-eq! 'conc-drain-ok (mesh-gateway-wait-drain! gw-ctrl 50) #t)
      (assert-eq! 'conc-no-resurrect (mesh-gateway-try-begin-start! gw-ctrl) #f)
      (let ((snap (mesh-gateway-stats-snapshot gw-ctrl)))
        (assert-eq! 'conc-stats-sum
          (mesh-gateway-stats-snap-total-requests snap)
          (+ (mesh-gateway-stats-snap-served-qwen snap)
             (mesh-gateway-stats-snap-served-gemma snap))))
      (assert-true! 'conc-telemetry-alist (pair? (mesh-gateway-sync-telemetry-alist gw-ctrl)))))
  ;; Verify min-headroom tracking & top-2 expert frequency ranking
  (let ((gw-stat (new-mesh-gateway-ctrl
                   max-conns: 4 init-phys-mb: 200 init-mtl-mb: 0
                   init-headroom-mb: 8192 init-resident-mb: 200)))
    (mesh-gateway-record-inference-stats! gw-stat "qwen-test" 4 #f #f 100 100 500 500 0 0 #f 10)
    (mesh-gateway-record-inference-stats! gw-stat "qwen-test" 4 #f #f 100 100 300 300 0 0 #f 10)
    (mesh-gateway-record-inference-stats! gw-stat "qwen-test" 4 #f #f 100 100 600 600 0 0 #f 10)
    (let ((stat-snap (mesh-gateway-stats-snapshot gw-stat)))
      (assert-eq! 'min-headroom-tracked
        (mesh-gateway-stats-snap-min-headroom-mb stat-snap) 300)
      (assert-eq! 'qwen-model-ci-contains-classified
        (mesh-gateway-stats-snap-served-qwen stat-snap) 3))
    (let* ((top (mesh-gateway-extract-top-experts (u32vector 0 0 0 2 2 1) 1 6 1 4))
           (v0  (vector-ref top 0)))
      (assert-eq! 'top-expert-0 (u32vector-ref v0 0) 0)
      (assert-eq! 'top-expert-1 (u32vector-ref v0 1) 2)))
  ;; Verify drain-completion posts ONLY when last connection leaves in STOPPING/CLOSED phase
  (let ((gw-drain (new-mesh-gateway-ctrl
                    max-conns: 4 init-phys-mb: 200 init-mtl-mb: 0
                    init-headroom-mb: 8192 init-resident-mb: 200)))
    (assert-eq! 'drain-start-1 (mesh-gateway-try-begin-start! gw-drain) #t)
    (assert-eq! 'drain-start-2 (mesh-gateway-finish-start! gw-drain) #t)
    (assert-eq! 'drain-enter (mesh-gateway-try-enter-conn! gw-drain) #t)
    (assert-eq! 'drain-begin-stop (mesh-gateway-try-begin-stop! gw-drain) #t)
    (let* ((fields (struct->list gw-drain))
           (comp   (atomic-box-ref (car (reverse fields)))))
      (assert-true! 'drain-comp-present (and comp #t))
      (assert-eq! 'drain-comp-not-ready-while-active (completion-ready? comp) #f)
      (assert-eq! 'drain-leave-zero (mesh-gateway-leave-conn! gw-drain) 0)
      (assert-eq! 'drain-comp-ready-after-last-leave (completion-ready? comp) #t)
      (assert-eq! 'drain-comp-wait-ok (completion-wait! comp) #t)))
  (emit-refute-probe! "concurrency" "mesh-gateway-sync-lifecycle:concurrent-cas-lifecycle-conns-and-stats-storm"))

(def (main . args)
  (run-itf-batch! args replay-itf-trace! run-adversarial-probes!))
