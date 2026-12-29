;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yanxu PBT for `DepthGatedFrechetCapQuantumFillAndStdlibMeshGatewayLaw.lean`:
;;;   1. Depth-gated Frechet calibration cap (`k <= 2` preserves 2.25x, `k >= 3` caps 1.35x)
;;;      and live `dflash-build-entropy-tree!` B=2 recovery under active `emp-p`.
;;;   2. Tier-aware quantum dark-slot fill (same-tier `5/6/7 -> 8` free fill + bounded
;;;      cross-tier `4 -> 8` `<= 1.15x`, strict Over-RAM spike rejection `> 1.15x`).
;;;   3. Native Gerbil-stdlib HTTP mesh gateway (`mesh-http-response-sink` + SSE exact-once).

(import :std/test
        :tao3k/kontinuum/runtime/epistemic-collapse/dflash-tree-builder
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-http-router
        :tao3k/kontinuum/std/contracts/host-http-port-capability)

(export depth-gated-frechet-cap-quantum-fill-and-stdlib-mesh-gateway-pbt-test)

(def depth-gated-frechet-cap-quantum-fill-and-stdlib-mesh-gateway-pbt-test
  (test-suite "depth-gated-frechet-cap-quantum-fill-and-stdlib-mesh-gateway-pbt"

    (test-case "Part A: depth-gated Frechet cap preserves B=2 headroom and caps k>=3"
      ;; Depth r=1 (`pi_prev = 1.0`) gives 0% Frechet boost for all p0, emp_p.
      (for-each
        (lambda (p0)
          (for-each
            (lambda (ep)
              (let ((s (dflash-frechet-coupled-step 1.0 p0 ep)))
                (check (< (abs (- s p0)) 1e-9) => #t)))
            '(0.25 0.50 0.72 0.88 0.92)))
        '(0.20 0.40 0.65 0.85 0.99))
      ;; k <= 2 preserves full 2.25x (147456) even when live emp-p > 0.
      (check (dflash-width-aware-cal-q16-cap 1 0.85) => 147456)
      (check (dflash-width-aware-cal-q16-cap 2 0.85) => 147456)
      (check (dflash-width-aware-cal-q16-cap 2 0.30) => 147456)
      ;; k >= 3 with active Frechet caps strictly at 1.35x (88474).
      (check (dflash-width-aware-cal-q16-cap 3 0.85) => 88474)
      (check (dflash-width-aware-cal-q16-cap 4 0.72) => 88474)
      (check (dflash-width-aware-cal-q16-cap 8 0.88) => 88474)
      ;; When Frechet is inactive (emp-p <= 0.0), all widths preserve 2.25x.
      (check (dflash-width-aware-cal-q16-cap 4 0.0) => 147456)
      (check (dflash-width-aware-cal-q16-cap 8 0.0) => 147456)
      ;; End-to-end B=2 admission recovery inside `dflash-build-entropy-tree!`:
      ;; marginal p0[1]=0.38 with calibrated diff-cal-q16=114688 (1.75x) and tau(2)=1.22
      ;; was falsely entropy-blocked under blind 1.35x cap (`1 + 0.38*1.35 = 1.513`),
      ;; and now cleanly admits B=2 (`1 + 0.38*1.75 = 1.665`).
      (let ((ht (make-u32vector 16 0))
            (hm (make-f32vector 32 0.0))
            (ot (make-s32vector 8 0))
            (op (make-s32vector 8 -1)))
        (do ((r 1 (+ r 1))) ((>= r 8))
          (u32vector-set! ht (* r 2) (+ 100 r))
          (u32vector-set! ht (+ (* r 2) 1) (+ 200 r)))
        (f32vector-set! hm 4 0.38)
        (f32vector-set! hm 8 0.05)
        (let-values (((vn _br _el)
                      (dflash-build-entropy-tree!
                        42 ht hm 8 ot op 8 5.0 22.0
                        (lambda (B) (cond ((<= B 2) 1.38) ((<= B 4) 2.10) (else 2.60)))
                        #f #f 0.02 0.35 1.0 114688 #f #f #f 0.80)))
          (check vn => 2))))

    (test-case "Part B: tier-aware quantum dark-slot fill and Over-RAM spike rejection"
      ;; Same hardware bucket (5/6/7 -> 8) uses 10800 bps and upgrades whenever el improves.
      (check (dflash-adaptive-quantum-ratio-bps 5 8) => 10800)
      (check (dflash-adaptive-quantum-ratio-bps 6 8) => 10800)
      (check (dflash-adaptive-quantum-ratio-bps 7 8) => 10800)
      (check (dflash-tier-aware-quantum-fill-width 6 8 2200 2200 2900 3150 150) => 8)
      ;; Cross-tier 4 -> 8 admits flat In-RAM coalesced silicon (tau ratio 1.12 <= 1.15)
      ;; when Renewal-Reward strictly improves.
      (check (dflash-adaptive-quantum-ratio-bps 4 8) => 11500)
      (check (dflash-tier-aware-quantum-fill-width 4 8 2000 2240 2600 3200 150) => 8)
      ;; Over-RAM latency spike (tau ratio 1.50 > 1.15) strictly rejected!
      (check (dflash-tier-aware-quantum-fill-width 4 8 2000 3000 2600 4500 150) => 4)
      ;; Same-tier exact fallback 3 -> 4 when 3 -> 8 exceeds 1.08x.
      (check (dflash-tier-aware-quantum-fill-width 3 8 1800 1850 2200 2450 150) => 8)
      (check (dflash-tier-aware-quantum-fill-width 3 8 1800 2400 2200 2450 150) => 3))

    (test-case "Part C: hermetic stdlib mesh-http-response-sink JSON and SSE framing"
      (let* ((resp (make-hermetic-http-response))
             (sink (make-mesh-http-response-sink resp)))
        (http-write-json-response sink "200 OK" (list->hash-table '(("ok" . #t))))
        (check (equal? (hermetic-http-response-status resp) (host-http-status-from-string "200 OK")) => #t)
        (check (and (http-str-find-sub (hermetic-http-response-body-string resp) "\"ok\":true" 0) #t) => #t))
      (let* ((resp (make-hermetic-http-response))
             (sink (make-mesh-http-response-sink resp))
             (out  (mesh-http-begin-sse! sink "200 OK" '(("X-Cache-Status" . "HIT")))))
        (mesh-http-write-sse-line! out "event: response.created\ndata: {\"ok\":true}\n")
        (mesh-http-write-sse-line! out "data: [DONE]\n")
        (check (equal? (hermetic-http-response-status resp) (host-http-status-from-string "200 OK")) => #t)
        (let ((body (hermetic-http-response-body-string resp)))
          (check (and (http-str-find-sub body "event: response.created" 0) #t) => #t)
          (check (and (http-str-find-sub body "data: [DONE]" 0) #t) => #t))))))
