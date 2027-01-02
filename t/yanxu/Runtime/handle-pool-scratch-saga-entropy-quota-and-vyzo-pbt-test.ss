;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Apple Silicon Metal 3, `[RED-NEG]`, ABBA & Vyzo `26.02` PBT Suite:
;;;   Gate A: Generational `device-handle-pool` live-sentinel `[RED-NEG]`
;;;           (freed-generation forgery & duplicate free-list prevention) +
;;;           `ExecutionResidencyGovernor` dual-channel `Std.Protocols.DispatchGuard`
;;;           ABBA speedup & live `.defmethod :around` invalidation.
;;;   Gate B: Live Metal 3 `gpu-prog-begin-wave!` MoE scratch allocation-failure
;;;           preservation `[RED-NEG]` + pending-commit drain + live Metal 3 blit.
;;;   Gate C: `EntropyWeightedLayerQuotaPolicy.` negative-cap / zero-cap /
;;;           negative-stride smuggling `[RED-NEG]` + 8-generic
;;;           `Std.Protocols.DispatchGuard` ABBA speedup + live `.defmethod :around`
;;;           invalidation + `trace-slot-dependencies` preservation.
;;;   Gate D: `DispatchResidencyGovernor` dual-channel `Std.Protocols.DispatchGuard`
;;;           ABBA speedup + live `.defmethod :around` invalidation.
;;;   Gate E: Vyzo `26.02` split functional & contract parity across
;;;           `capacity-rebalance`, `gossip-scoring`, and `graph-diff-morphism`.

(import :std/test
        (only-in :clan/poo/object .@ .call)
        (only-in :clan/poo/mop .defmethod prototype qualifier)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability
                 host-clock-now-s)
        :tao3k/kontinuum/std/ops/binary-cursor-ops
        :tao3k/kontinuum/runtime/substrate-actuators/blind-gpu-device-adapter
        :tao3k/kontinuum/runtime/wavefront/device-program
        :tao3k/kontinuum/runtime/wavefront/device-program-waves
        :tao3k/kontinuum/std/lease/execution-residency-governor
        :tao3k/kontinuum/std/lease/dispatch-residency-governor
        :tao3k/kontinuum/std/lease/entropy-weighted-layer-quota
        :tao3k/kontinuum/reasoning/evolution/capacity-rebalance
        :tao3k/kontinuum/reasoning/evolution/gossip-scoring
        :tao3k/kontinuum/std/algorithms/graph-diff-morphism)

(export handle-pool-scratch-saga-entropy-quota-and-vyzo-pbt-test)

(def (%elapsed-us thunk)
  (let* ((t0 (host-clock-now-s))
         (_  (thunk))
         (t1 (host-clock-now-s)))
    (max 0.001 (* (- t1 t0) 1000000.0))))

(def (%abba-bench n-iters baseline-fn guarded-fn)
  (let* ((a1 (%elapsed-us (lambda () (do ((i 0 (fx+ i 1))) ((fx>= i n-iters)) (baseline-fn)))))
         (b1 (%elapsed-us (lambda () (do ((i 0 (fx+ i 1))) ((fx>= i n-iters)) (guarded-fn)))))
         (b2 (%elapsed-us (lambda () (do ((i 0 (fx+ i 1))) ((fx>= i n-iters)) (guarded-fn)))))
         (a2 (%elapsed-us (lambda () (do ((i 0 (fx+ i 1))) ((fx>= i n-iters)) (baseline-fn)))))
         (base-us (* 0.5 (+ a1 a2)))
         (guard-us (* 0.5 (+ b1 b2))))
    (values (/ base-us n-iters) (/ guard-us n-iters) (/ base-us guard-us))))

(def handle-pool-scratch-saga-entropy-quota-and-vyzo-pbt-test
  (test-suite "handle-pool-scratch-saga-entropy-quota-and-vyzo-pbt"

    ;; =======================================================================
    ;; Gate A: Generational Device Handle Pool Live-Sentinel `[RED-NEG]` +
    ;;         ExecutionResidencyGovernor Dual-Channel DispatchGuard ABBA
    ;; =======================================================================
    (test-case "Gate-A: device-handle-pool live-sentinel and dual-channel execution residency guard"
      (let* ((pool (new-device-handle-pool))
             (tok1 (device-handle-pool-acquire-buf! pool 4096)))
        (check (device-handle-token? tok1) => #t)
        (check (device-handle-pool-valid-token? pool tok1) => #t)
        (let ((sid (device-handle-token-slot-id tok1))
              (g1  (device-handle-token-generation tok1)))
          (check (device-handle-pool-release-buf! pool tok1) => #t)
          ;; Stale live token rejected
          (check (device-handle-pool-valid-token? pool tok1) => #f)
          (check (device-handle-pool-release-buf! pool tok1) => #f)
          ;; [RED-NEG]: Forged token carrying bumped release generation (g1 + 1)
          ;; or zero sentinel MUST be rejected by both valid-token? and release-buf!
          (let ((forged-next (make-device-handle-token sid (fx+ g1 1) 4096))
                (forged-zero (make-device-handle-token sid 0 4096)))
            (check (device-handle-pool-valid-token? pool forged-next) => #f)
            (check (device-handle-pool-release-buf! pool forged-next) => #f)
            (check (device-handle-pool-valid-token? pool forged-zero) => #f)
            (check (device-handle-pool-release-buf! pool forged-zero) => #f))
          ;; Free-list multiplicity remains strictly 1; re-acquire recycles slot with higher gen
          (let ((st (device-handle-pool-stats pool)))
            (check (cdr (assq 'free-bufs st)) => 1)
            (check (cdr (assq 'live-bufs st)) => 0))
          (let ((tok2 (device-handle-pool-acquire-buf! pool 4096)))
            (check (device-handle-token? tok2) => #t)
            (check (device-handle-token-slot-id tok2) => sid)
            (check (> (device-handle-token-generation tok2) (fx+ g1 1)) => #t)
            (check (device-handle-pool-valid-token? pool tok2) => #t)
            (check (device-handle-pool-release-buf! pool tok2) => #t))))
      ;; ABBA benchmark: raw `exec-residency-mode` vs dual-channel `exec-residency-mode-guarded`
      (let-values (((base-us guard-us speedup)
                    (%abba-bench
                      20
                      (lambda () (exec-residency-mode DefaultExecutionResidencyPolicy. #t #t 1 #f))
                      (lambda () (exec-residency-mode-guarded DefaultExecutionResidencyPolicy. #t #t 1 #f)))))
        (check (exec-residency-mode-guarded DefaultExecutionResidencyPolicy. #t #t 1 #f)
               => 'platform-bounded-execution)
        (check (> speedup 10.0) => #t)
        (displayln "  [Gate-A] ExecutionResidency dual-channel ABBA: raw=" base-us " us guarded=" guard-us " us speedup=" speedup "x"))
      ;; Live `.defmethod :around` immediately invalidates the dual-channel guard!
      (let ((intercepted? #f))
        (.defmethod (exec-residency-mode (p (prototype ExecutionResidencyBase.))
                                         admit-gpu? mem-admit? plvl zero-gpu?)
          (qualifier around)
          (set! intercepted? #t)
          (call-next-method))
        (let ((res (exec-residency-mode-guarded DefaultExecutionResidencyPolicy. #t #t 1 #f)))
          (check intercepted? => #t)
          (check res => 'platform-bounded-execution))))

    ;; =======================================================================
    ;; Gate B: Live Metal 3 MoE Scratch Allocation-Failure Preservation & Blit
    ;; =======================================================================
    (test-case "Gate-B: live Metal 3 MoE scratch OOM preservation and blit parity"
      (dock-blind-gpu-device-capability!)
      (let* ((prog   (gpu-prog-create #f 128))
             (nbytes 4096)
             (bsrc   (gpu-prog-alloc-raw-buf! prog nbytes 0))
             (bdst   (gpu-prog-alloc-raw-buf! prog nbytes 0))
             (src-u8 (make-u8vector nbytes #xA5))
             (dst-u8 (make-u8vector nbytes 0))
             (tape   (make-u8vector +dev-disp-bytes+ 0)))
        (unwind-protect
          (begin
            (check (>= bsrc 0) => #t)
            (check (>= bdst 0) => #t)
            ;; Live Metal 3 GPU blit roundtrip verification
            (gpu-prog-write-u8! prog bsrc 0 src-u8 nbytes)
            (pack-gpu-blit-copy-256b! tape 0 bsrc bdst nbytes 0 0)
            (let ((tk (gpu-prog-submit-tape! prog tape 1)))
              (check (>= tk 0) => #t)
              (check (gpu-prog-wait-ticket! prog tk) => 0)
              (gpu-prog-release-tickets! prog))
            (gpu-prog-read-u8! prog bdst 0 dst-u8 nbytes)
            (check (u8vector-ref dst-u8 0) => #xA5)
            (check (u8vector-ref dst-u8 (- nbytes 1)) => #xA5)
            ;; [RED-NEG]: Force MoE scratch allocation failure (`nb < 0`) via
            ;; oversized `max-moe-h`; MUST fail closed (`-6`) and preserve
            ;; live `(moe-tmp-buf, moe-tmp-bytes)` intact on live Metal 3!
            (set! (gpu-program-has-moe? prog) #t)
            (set! (gpu-program-moe-tmp-buf prog) bsrc)
            (set! (gpu-program-moe-tmp-bytes prog) nbytes)
            (set! (gpu-program-max-moe-h prog) 100000000000)
            (let* ((toks (make-s32vector 1 0))
                   (rc   (gpu-prog-begin-wave! prog toks 1 0 #f)))
              (check rc => -6)
              (check (gpu-program-moe-tmp-buf prog) => bsrc)
              (check (gpu-program-moe-tmp-bytes prog) => nbytes))
            ;; Verify preserved `bsrc` is still live and readable on Metal 3
            (let ((chk-u8 (make-u8vector 64 0)))
              (gpu-prog-read-u8! prog bsrc 0 chk-u8 64)
              (check (u8vector-ref chk-u8 0) => #xA5))
            (set! (gpu-program-moe-tmp-buf prog) -1))
          (gpu-prog-close! prog))))

    ;; =======================================================================
    ;; Gate C: EntropyWeightedLayerQuotaPositivity `[RED-NEG]` + 8-Generic
    ;;         `Std.Protocols.DispatchGuard` ABBA + Live Override + Slot Deps
    ;; =======================================================================
    (test-case "Gate-C: entropy-weighted layer quota smuggling rejection and revision-guarded ABBA"
      (let* ((pol     EntropyWeightedLayerQuotaPolicy.)
             (old-c   (vector 16 16))
             (good-c  (vector 24 8))
             (neg-c   (vector -100 120))
             (zero-c  (vector 0 32))
             (strides (vector 100 100))
             (neg-st  (vector 100 -50))
             (weights (vector 2048 1024)))
        ;; Valid positive rebalance admitted
        (check (layer-quota-policy-rebalance-admissible-guarded? pol old-c good-c strides 4000 1 1) => #t)
        ;; [RED-NEG]: Negative-cap wired-byte smuggling MUST be rejected!
        (check (layer-quota-policy-rebalance-admissible-guarded? pol old-c neg-c strides 4000 1 1) => #f)
        ;; [RED-NEG]: Zero-cap layer starvation MUST be rejected!
        (check (layer-quota-policy-rebalance-admissible-guarded? pol old-c zero-c strides 4000 1 1) => #f)
        ;; [RED-NEG]: Negative stride MUST be rejected by both rebalance and allocation!
        (check (layer-quota-policy-rebalance-admissible-guarded? pol old-c good-c neg-st 4000 1 1) => #f)
        (check (layer-quota-policy-allocate-caps-guarded pol weights neg-st 4000 64 4) => #f)
        ;; Valid heterogeneous allocation conserved under budget
        (let ((alloc (layer-quota-policy-allocate-caps-guarded pol weights strides 4000 64 4)))
          (check (vector? alloc) => #t)
          (check (<= (layer-quota-policy-wired-bytes-guarded pol alloc strides) 4000) => #t))
        ;; Slot dependencies preserved under guarded dispatch
        (let ((deps (entropy-layer-quota-policy-slot-dependencies pol)))
          (check (pair? deps) => #t)
          (check (and (memq 'rebalance-hysteresis-slots deps) #t) => #t))
        ;; ABBA benchmark: raw vs revision-guarded `layer-quota-policy-rebalance-admissible?`
        (let-values (((base-us guard-us speedup)
                      (%abba-bench
                        20
                        (lambda () (layer-quota-policy-rebalance-admissible? pol old-c good-c strides 4000 1 1))
                        (lambda () (layer-quota-policy-rebalance-admissible-guarded? pol old-c good-c strides 4000 1 1)))))
          (check (> speedup 10.0) => #t)
          (displayln "  [Gate-C] EntropyWeightedLayerQuota ABBA: raw=" base-us " us guarded=" guard-us " us speedup=" speedup "x"))
        ;; Live `.defmethod :around` immediately invalidates revision guard!
        (let ((hit-around? #f))
          (.defmethod (layer-quota-policy-rebalance-admissible?
                        (p (prototype EntropyWeightedLayerQuotaPolicy.))
                        old-caps-vec new-caps-vec strides-vec
                        total-budget-bytes submit-epoch comp-epoch)
            (qualifier around)
            (set! hit-around? #t)
            (call-next-method))
          (check (layer-quota-policy-rebalance-admissible-guarded? pol old-c good-c strides 4000 1 1) => #t)
          (check hit-around? => #t))))

    ;; =======================================================================
    ;; Gate D: DispatchResidencyGovernor Dual-Channel DispatchGuard ABBA
    ;; =======================================================================
    (test-case "Gate-D: dispatch-residency-governor dual-channel guard ABBA and live invalidation"
      (let ((gov (make-dispatch-residency-governor)))
        (check (.call gov classify-mode #f #t 2) => 'conservative-replay)
        (check (classify-dispatch-residency-mode-guarded DispatchResidencyPolicy. #f #t 1)
               => 'pressure-contracted)
        (let-values (((base-us guard-us speedup)
                      (%abba-bench
                        20
                        (lambda () (classify-dispatch-residency-mode DispatchResidencyPolicy. #f #t 1))
                        (lambda () (classify-dispatch-residency-mode-guarded DispatchResidencyPolicy. #f #t 1)))))
          (check (> speedup 10.0) => #t)
          (displayln "  [Gate-D] DispatchResidency dual-channel ABBA: raw=" base-us " us guarded=" guard-us " us speedup=" speedup "x"))
        (let ((hit-around? #f))
          (.defmethod (classify-dispatch-residency-mode
                        (policy (prototype DispatchResidencyPolicy.))
                        zero-gpu-bypass? gpu-admit? pressure-level)
            (qualifier around)
            (set! hit-around? #t)
            (call-next-method))
          (check (classify-dispatch-residency-mode-guarded DispatchResidencyPolicy. #f #t 1)
                 => 'pressure-contracted)
          (check hit-around? => #t))))

    ;; =======================================================================
    ;; Gate E: Vyzo `26.02` Split Functional & Export Parity
    ;; =======================================================================
    (test-case "Gate-E: Vyzo 26.02 split functional parity across capacity-rebalance, gossip-scoring, graph-diff-morphism"
      ;; 1. capacity-rebalance + capacity-rebalance-policy
      (check (capacity-rebalance-sealed?) => #t)
      (check (capacity-rebalance-policy-safe? CapacityRebalancePolicy.) => #t)
      (check (capacity-rebalance-policy-safe? EvolvableCapacityRebalancePolicy.) => #t)
      ;; 2. gossip-scoring + gossip-scoring-policy
      (check (gossip-scoring-sealed?) => #t)
      (let* ((k1 (gossip-content-key "target-a" "{\"b\":2,\"a\":1}"))
             (k2 (gossip-content-key "target-a" "{\"a\":1,\"b\":2}"))
             (lg (make-peer-score-ledger local-peer-id: "node-pbt")))
        (check (string=? k1 k2) => #t)
        (check (peer-score-ledger? lg) => #t)
        (check (gossip-peer-admitted? lg "peer-x") => #t)
        (gossip-ledger-apply-penalty! lg "peer-x" "sc-1" 60)
        (check (gossip-peer-admitted? lg "peer-x") => #f))
      ;; 3. graph-diff-morphism + graph-diff-morphism-codec
      (let* ((gdm (graph-diff-morphism-create 64))
             (u8  (encode-graph-diff-wave-u8 "w-1" "deadbeef" "active" 3 4 32 0 7))
             (pkt (decode-graph-diff-wave-u8 u8)))
        (check (graph-diff-morphism? gdm) => #t)
        (check (graph-diff-safe? gdm) => #t)
        (check (string=? (.@ pkt wave-id) "w-1") => #t)
        (check (.@ pkt graph-epoch) => 3)
        (check (.@ pkt cone-mask) => 7)))))
