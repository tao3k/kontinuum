;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yanxu PBT for Over-RAM 4-Stream HC + GDN + MoE Per-Layer Pyramidal OOPP
;;; Prefill Law (`OOPP-HC-OR`, `OoppHcGdnMoeOverRamPyramidLaw.lean` +
;;; `oopp_hc_gdn_moe_overram_pyramid_spec.qnt`).

(import :std/test
        :tao3k/kontinuum/runtime/wavefront/oopp-wave-planner)

(export oopp-hc-gdn-moe-overram-pyramid-pbt-test)

(def oopp-hc-gdn-moe-overram-pyramid-pbt-test
  (test-suite "OOPP-HC-OR: Over-RAM 4-Stream HC + GDN + MoE Per-Layer Pyramidal Prefill"

    (test-case "Theorem 1: Executor path routing is total and fail-closed"
      (check (oopp-hc-gdn-moe-exec-path #t #t 2)  => 'inram-1cb)
      (check (oopp-hc-gdn-moe-exec-path #t #f 2)  => 'inram-1cb)
      (check (oopp-hc-gdn-moe-exec-path #f #t 2)  => 'overram-per-layer)
      (check (oopp-hc-gdn-moe-exec-path #f #f 2)  => 'flat)
      (check (oopp-hc-gdn-moe-exec-path #t #t -1) => 'flat)
      (check (oopp-hc-gdn-moe-exec-path #f #t -1) => 'flat))

    (test-case "Theorem 2 & 5: Qwen4-35B Over-RAM admitted with warmup >= 1 and 64-aligned ns*H"
      ;; Qwen4-35B-A3B: ns=4, H=2048, nl=40, warmup=1 (bulk) or 4 (tail), omh=#f, range-hook=#t
      (check (oopp-hc-gdn-moe-overram-admissible? 4 2048 40 1 2 #f #t) => #t)
      (check (oopp-hc-gdn-moe-overram-admissible? 4 2048 40 4 2 #f #t) => #t)
      (check (oopp-hc-gdn-moe-overram-admissible? 4 2048 40 1 2 #t #t) => #t)
      ;; Fail-closed boundaries
      (check (oopp-hc-gdn-moe-overram-admissible? 4 2048 40 0 2 #f #t) => #f)  ;; warmup=0 violates Layer-0 PLE
      (check (oopp-hc-gdn-moe-overram-admissible? 4 2048 40 40 2 #f #t) => #f) ;; warmup>=nl
      (check (oopp-hc-gdn-moe-overram-admissible? 4 2048 40 1 -1 #f #t) => #f) ;; missing b-hc-tmp
      (check (oopp-hc-gdn-moe-overram-admissible? 4 2048 40 1 2 #f #f) => #f)  ;; no hook
      (check (oopp-hc-gdn-moe-overram-admissible? 1 2048 40 1 2 #f #t) => #f)  ;; ns < 2
      (check (oopp-hc-gdn-moe-overram-admissible? 4 2049 40 1 2 #f #t) => #f)  ;; (ns*H)%64 != 0
      ;; Backward compatibility of existing `oopp-hc-gdn-moe-pyramid-admissible?`
      (check (oopp-hc-gdn-moe-pyramid-admissible? 4 2048 40 3 4 #t) => #t)
      (check (oopp-hc-gdn-moe-pyramid-admissible? 4 2048 40 3 4 #f) => #f))

    (test-case "Theorem 3: Plan preserves Layer-0 full cb and compacts deep layers monotonically"
      (let* ((nl 40)
             (H  2048)
             (lays (make-vector nl #f))
             (_    (do ((l 0 (fx+ l 1))) ((fx>= l nl))
                     (vector-set! lays l
                       (make-oopp-layer-desc l (* l 10) (+ (* l 10) 10) (+ (* l 10) 4)
                                             (not (fx= (fxmodulo (fx+ l 1) 4) 0)) #t
                                             0 1 2 H 0 -1 -1 -1 -1 (+ (* l 10) 6)))))
             (meta (make-oopp-graph-meta #t 'pyramid-hc-gdn-moe nl H 0 lays '#(3 7 11 15 19 23 27 31 35 39) 4 2))
             (plan (plan-oopp-wave meta 512 4 0 32 #f #t #f))
             (lt   (oopp-wave-plan-layer-tokens plan)))
        (check (oopp-wave-plan-mode plan) => 'pyramid-hc-gdn-moe)
        (check (vector-ref lt 0) => 512)
        (check (fx< (vector-ref lt (fx- nl 1)) 512) => #t)
        (do ((l 1 (fx+ l 1))) ((fx>= l nl))
          (check (fx<= (vector-ref lt l) (vector-ref lt (fx- l 1))) => #t))))

    (test-case "Theorem 6: Over-RAM tail conservation never shatters <=1280 tails into extra NVMe sweeps"
      ;; In-RAM default preserves dyadic tail split
      (check (oopp-split-tail-chunks '(1024 1024 254))    => '(1024 1024 128 64 62))
      (check (oopp-split-tail-chunks '(1024 1024 254) #t) => '(1024 1024 128 64 62))
      ;; Over-RAM (`split-small-tail? = #f`) preserves single tail sweep for `<= 1280`
      (check (oopp-split-tail-chunks '(1024 1024 254) #f) => '(1024 1024 254))
      (check (oopp-split-tail-chunks '(1024 160) #f)      => '(1024 160))
      (check (oopp-split-tail-chunks '(1024 96) #f)       => '(1024 96))
      ;; Still splits `> 1280` tails safely
      (check (oopp-split-tail-chunks '(1500) #f)          => '(1024 476)))))
