;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; End-to-End Verification Suite for `Server` Plane Mounting of `Runtime.Jepa`:
;;;   - `Server.epistemic-plane/jepa-duplex-serving-bridge` session lifecycle,
;;;   - `Server.http-plane/metrics-routes` Prometheus exposition of `JepaTelemetryCollector.`.

(import :std/test
        :tao3k/kontinuum/runtime/jepa/types
        :tao3k/kontinuum/runtime/jepa/quotient-manifold
        :tao3k/kontinuum/runtime/jepa/duplex-provenance
        :tao3k/kontinuum/server/epistemic-plane/jepa-duplex-serving-bridge
        :tao3k/kontinuum/server/http-plane/metrics-routes)

(export jepa-duplex-serving-bridge-pbt-test)

(def jepa-duplex-serving-bridge-pbt-test
  (test-suite "Server.EpistemicPlane & Prometheus Metrics Unidirectional Integration over Runtime.Jepa"

    (test-case "Serving duplex session ingests still-ring frame, graduates turns, blocks 3-hop injection, and exports Prometheus lines"
      (reset-jepa-framework-metrics!)
      (let* ((sess    (create-serving-jepa-duplex-session 16 4))
             (peng    (serving-jepa-duplex-session-provenance-eng sess))
             (deltas  (let ((v (make-s32vector 64 1)))
                        (s32vector-set! v 5 42)
                        (s32vector-set! v 19 37)
                        v))
             (digests (make-s32vector 64 7001))
             (fr      (serving-jepa-ingest-ring-frame! sess deltas digests))
             (anc     (make-f32vector 16 0.4))
             (t1      (serving-jepa-execute-turn!
                        sess "serve-ui-click" anc anc
                        (lambda () "{\"op\":\"click\",\"x\":12,\"y\":34}")))
             (t2      (serving-jepa-execute-turn!
                        sess "serve-ui-click" anc anc
                        (lambda () "{\"op\":\"click\",\"x\":56,\"y\":78}")))
             (t3      (serving-jepa-execute-turn!
                        sess "serve-ui-click" anc anc
                        (lambda () "{\"op\":\"click\",\"x\":90,\"y\":12}"))))
        (check (jepa-differential-frame-receipt-skipped-tiles fr) => 62)
        (check (jepa-differential-frame-receipt-dirty-tiles fr) => 2)
        (check (jepa-turn-graduation-receipt-turn-mode t1) => 'exact-maxwell-demon-seed)
        (check (jepa-turn-graduation-receipt-turn-mode t2) => 'coalesced-zero-lmhead)
        (check (jepa-turn-graduation-receipt-turn-mode t3) => 'graduated-l0-morphism-hit)
        (check (jepa-turn-graduation-receipt-gpu-wakes t3) => 0)

        ;; 3-hop indirect injection via serving bridge -> parked SRFI-226 continuation -> rejected cleanly
        (jepa-ascent-record-fact! peng 1 'untrusted-screen-or-web-payload)
        (jepa-ascent-record-fact! peng 2 'trusted-system-state)
        (jepa-ascent-record-derivation! peng 1 2)
        (jepa-ascent-bind-clause-fact! peng 77 2)
        (let* ((ar   (serving-jepa-dispatch-action!
                       sess ExecutePrivilegedSystemAction. 'trusted-system-state
                       (lambda () 'unauthorized) clause-id: 77))
               (susp (:- (jepa-actuation-receipt-payload-or-susp ar) jepa-suspended-actuation))
               (rej  (serving-jepa-reject-action! sess susp)))
          (check (jepa-actuation-receipt-status ar) => 'suspended-for-user-approval)
          (check (jepa-actuation-receipt-status rej) => 'rejected-and-retracted))

        ;; Verify Prometheus exposition lines include `JepaTelemetryCollector.` metrics!
        (let* ((prom-lines (build-std-telemetry-prometheus-metrics))
               (joined     (apply string-append prom-lines)))
          (check (and (string-contains joined "jepa_skipped_stationary_tiles") #t) => #t)
          (check (and (string-contains joined "jepa_graduated_l0_morphism_hits") #t) => #t)
          (check (eq? (cdr (assq 'jepa-module-identity (serving-jepa-metrics-snapshot))) 'jepa) => #t))))))
