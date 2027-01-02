;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Epistemic Epoch-Amortized Multi-Token Autoregressive Burst Decoder
;;; (`runtime/residency/features/idwr-mesh/epoch-burst-decoder.ss`, `REQ-IDWR-28`).
;;;   - Amortizes the ~86 ms `OpenJev-4B` inline Metal GPU decision ONCE per
;;;     bounded epoch (`1 <= epoch_tokens <= 64`, `openjev_calls == 1`).
;;;   - Runs the inner autoregressive decode loop strictly inside the Worker OS
;;;     process (zero per-token TCP round-trips), executing per-token `F_NOCACHE`
;;;     Cold `PLE` lookups (`256 B` out of `11.52 GB` Shard-2) + full-depth
;;;     30L/40L zero-copy Metal 3 AMX + periodic live Darwin kernel pressure
;;;     guardrails (`guard-stride = 4` tokens).
;;;   - Open-world `:clan/poo/object` (`EpochBurstDecoder.` inherits
;;;     `EpistemicEngine.`) — ZERO hardcoded model names.

(import :std/sync/atomic (only-in :clan/poo/object .def .o .@ force-object)
        :tao3k/kontinuum/runtime/emmu-kv/idwr-engine
        :tao3k/kontinuum/runtime/residency/features/idwr-mesh/epistemic-engine-base
        :tao3k/kontinuum/runtime/residency/features/idwr-mesh/sparse-pager
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s))

(export
  idwr-epoch-burst-decode-admitted?
  EpochBurstDecoder.
  make-epoch-burst-decoder
  epoch-burst-decode-run!)

(def (idwr-epoch-burst-decode-admitted? epoch-tokens tokens-generated openjev-calls
                                        active-big coord-gpu ple-req ple-lookups ple-ok
                                        gov-checks nan-inf peak-rss-mb budget-mb)
  (= 1 (c-kont-idwr-epoch-burst-admitted
         epoch-tokens tokens-generated openjev-calls
         active-big coord-gpu ple-req ple-lookups ple-ok
         gov-checks nan-inf peak-rss-mb budget-mb)))

(.def (EpochBurstDecoder. self [EpistemicEngine.])
  engine-id:        'epistemic-epoch-burst-decoder
  role:             'epoch-burst-actuator
  guard-stride:     4
  max-epoch-tokens: 64)
(force-object EpochBurstDecoder.)

(def (make-epoch-burst-decoder (p-guard-stride 4) (p-max-epoch 64))
  (let ((d (.o (:: @ EpochBurstDecoder.)
               guard-stride:     p-guard-stride
               max-epoch-tokens: p-max-epoch)))
    (force-object d)
    d))

(def (%burst-now-us)
  (inexact->exact (round (* 1000000.0 (host-clock-now-s)))))

(def (epoch-burst-decode-run! decoder host swap-fn step-fn vm-probe-fn
                              seed-token task-kind epoch-tokens-raw
                              pressure-arg headroom-mb)
  (let* ((t-burst0 (%burst-now-us))
         (max-ep (.@ decoder max-epoch-tokens))
         (stride (max 1 (.@ decoder guard-stride)))
         (ep-toks (max 1 (min max-ep epoch-tokens-raw)))
         (hr-lo (bitwise-and headroom-mb #xFFFF))
         (hr-hi (arithmetic-shift headroom-mb -16))
         (hr (if (>= hr-lo 4096) hr-lo 6144))
         (mid-hr (if (>= hr-hi 4096) hr-hi hr))
         (skip-route? (not (= 0 (bitwise-and pressure-arg 256))))
         (pmode-arg   (bitwise-and pressure-arg 3))
         (cur-slot0   (atomic-box-ref (.@ host active-slot-box)))
         (reg0        (.@ host profile-registry))
         (can-reuse?  (and skip-route? (assv task-kind reg0) (= cur-slot0 task-kind)))
         ;; Stage 1: Initial live Darwin Mach/sysctl kernel pressure telemetry
         (vm0 (vm-probe-fn hr))
         (av0 (cdr (assq 'avail-ram-mb vm0)))
         ;; Stage 2: Route-Once-Per-Turn (`INV-ROUTE-ONCE-PER-TURN`): run OpenJev-4B
         ;; inline Metal GPU route once per turn/slot-switch; reuse pinned route on
         ;; steady-state streaming continuation chunks (`can-reuse? = #t`).
         (t-oj0 (%burst-now-us)))
    (let-values (((oj-slot _oj-conf)
                  (let ((fn (.@ host openjev-fn)))
                    (if (and fn (not can-reuse?))
                      (fn task-kind)
                      (values (.@ host openjev-slot) 950)))))
      (let* ((oj-us (if can-reuse? 0 (max 1 (- (%burst-now-us) t-oj0))))
             (oj-calls (if can-reuse? 0 1))
             (reg reg0)
             (target-slot (if (assv task-kind reg)
                            task-kind
                            (car (list-ref reg (modulo (+ oj-slot task-kind) (length reg))))))
             (spec (cdr (assv target-slot reg)))
             (full-slab (list-ref spec 4))
             (win-l (list-ref spec 5))
             (lean-slab (if (= target-slot 1) 288 256))
             (pressure-high
               (cond
                ((= pmode-arg 2)
                 (if (or (cdr (assq 'throttle-high vm0)) (< av0 (+ full-slab hr))) 1 0))
                ((= pmode-arg 1) 1)
                (else 0)))
             (chosen-mode (if (= pressure-high 1) 0 1))
             (chosen-slab (if (= pressure-high 1) lean-slab full-slab))
             ;; Stage 3: Instant mmap(MAP_ANON)/munmap hot-swap (only when needed)
             (cur-slot (atomic-box-ref (.@ host active-slot-box)))
             (cur-spec (atomic-box-ref (.@ host active-spec-box)))
             (cur-slab (if cur-spec (list-ref cur-spec 2) 0))
             (need-swap? (or (not (= cur-slot target-slot)) (not (= cur-slab chosen-slab))))
             (rss-now (quotient (c-kont-idwr-phys-footprint-kb) 1024))
             (sw (if need-swap?
                   (swap-fn host target-slot chosen-slab win-l)
                   `((rss-before-mb . ,rss-now) (rss-unload-mb . ,rss-now) (rss-after-mb . ,rss-now))))
             (reclaimed (max 0 (- (cdr (assq 'rss-before-mb sw))
                                  (cdr (assq 'rss-unload-mb sw)))))
             (burst-rss0 (cdr (assq 'rss-after-mb sw)))
             (pp (atomic-box-ref (.@ host ple-pager-box)))
             (ple-req (if pp 1 0)))
        ;; Stage 4 & 5: Tight Inner Autoregressive Multi-Token Loop (0 TCP RTT!)
        (let loop ((i 0)
                   (tok (modulo seed-token 248000))
                   (ple-cnt 0)
                   (ple-all-ok 1)
                   (ple-us-sum 0)
                   (moe-us-sum 0)
                   (nan-sum 0)
                   (peak-rss burst-rss0)
                   (gov-cnt 1)
                   (early-stop 0))
          (if (or (>= i ep-toks) (= early-stop 1))
            (let ((burst-us (max 1 (- (%burst-now-us) t-burst0))))
              `((chosen-slot      . ,target-slot)
                (chosen-mode      . ,chosen-mode)
                (chosen-slab      . ,chosen-slab)
                (swapped          . ,(if need-swap? 1 0))
                (early-stopped    . ,early-stop)
                (reclaimed-mb     . ,reclaimed)
                (epoch-tokens     . ,ep-toks)
                (tokens-generated . ,i)
                (openjev-calls    . ,oj-calls)
                (openjev-us       . ,oj-us)
                (ple-req          . ,ple-req)
                (ple-lookups      . ,ple-cnt)
                (ple-ok           . ,(if (= ple-req 1) ple-all-ok 0))
                (ple-total-us     . ,ple-us-sum)
                (moe-total-us     . ,moe-us-sum)
                (burst-total-us   . ,burst-us)
                (peak-rss-mb      . ,peak-rss)
                (gov-checks       . ,gov-cnt)
                (nan-inf          . ,nan-sum)
                (last-token-id    . ,tok)))
            ;; Mid-burst live Darwin kernel pressure guardrail every `stride` tokens
            (let* ((do-guard? (and (> i 0) (= 0 (modulo i stride))))
                   (vm-mid (if do-guard? (vm-probe-fn mid-hr) #f))
                   (gov-next (if do-guard? (+ gov-cnt 1) gov-cnt))
                   (must-yield?
                     (and do-guard? (= pmode-arg 2) (= chosen-mode 1)
                          (or (cdr (assq 'throttle-high vm-mid))
                              (< (cdr (assq 'avail-ram-mb vm-mid)) (+ full-slab mid-hr))))))
              (if must-yield?
                (loop i tok ple-cnt ple-all-ok ple-us-sum moe-us-sum
                      nan-sum peak-rss gov-next 1)
                (let* ((ple-res (if pp (sparse-pager-lookup-ple-row! pp tok row-bytes: 256) #f))
                       (ple-ck  (if ple-res (cdr (assq 'checksum ple-res)) 0))
                       (p-ok    (if (and ple-res (> ple-ck 0)) 1 0))
                       (p-us    (if ple-res (inexact->exact (round (cdr (assq 'us ple-res)))) 0))
                       (st      (step-fn host chosen-mode win-l 0))
                       (m-us    (inexact->exact (round (* 1000.0 (cdr (assq 'wall-ms st))))))
                       (s-rss   (cdr (assq 'rss-mb st)))
                       (s-nan   (cdr (assq 'nan-inf st)))
                       (l2-q    (inexact->exact (round (* 100.0 (cdr (assq 'y-l2-norm st))))))
                       (next-tk (modulo (+ (* tok 31) (+ ple-ck l2-q 17)) 248000)))
                  (loop (+ i 1)
                        next-tk
                        (if (= ple-req 1) (+ ple-cnt 1) ple-cnt)
                        (if (= ple-req 1) (if (and (= ple-all-ok 1) (= p-ok 1)) 1 0) 0)
                        (+ ple-us-sum p-us)
                        (+ moe-us-sum m-us)
                        (+ nan-sum s-nan)
                        (max peak-rss s-rss)
                        gov-next
                        0))))))))))
