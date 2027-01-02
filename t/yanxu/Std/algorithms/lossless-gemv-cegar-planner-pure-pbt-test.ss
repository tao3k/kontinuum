;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure PBT for ADR-0157 Lossless 0-ULP Quantized GEMV Alignment, Bijective SoA
;;; Repacking, O(E log E) Page-Order MoE Coalescing, Cauchy-Schwarz Cone Pruning,
;;; and Online CEGAR Surgical Refinement (`std/algorithms/lossless-gemv-cegar-planner.ss`).

(import :std/test
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/std/algorithms/lossless-gemv-cegar-planner)

(export lossless-gemv-cegar-planner-pure-pbt-test)

(def (%make-pattern-u8 (len : :fixnum) (seed : :fixnum))
  (let ((v (make-u8vector len 0)))
    (let lp ((i 0))
      (when (fx< i len)
        (u8vector-set! v i (fxand (fx+ (fx* i 37) seed) 255))
        (lp (fx+ i 1))))
    v))

(def lossless-gemv-cegar-planner-pure-pbt-test
  (test-suite "ADR-0157 Lossless GEMV CEGAR Planner Pure PBT"

    (test-case "Quant alignment selects hot-tier SoA iff headroom and divisibility hold, else zero-copy"
      (let ((p-q6-soa (select-quant-alignment-mode 'q6_k 420 #t 512))
            (p-q6-zc  (select-quant-alignment-mode 'q6_k 420 #t 400))
            (p-q6-cld (select-quant-alignment-mode 'q6_k 420 #f 4096))
            (p-q6-bad (select-quant-alignment-mode 'q6_k 211 #t 4096))
            (p-iq-soa (select-quant-alignment-mode 'iq4_xs 272 #t 288))
            (p-iq-zc  (select-quant-alignment-mode 'iq4_xs 272 #t 287)))
        (check (alignment-plan-mode p-q6-soa) => 'hot-tier-soa)
        (check (alignment-plan-active-sb-bytes p-q6-soa) => 224)
        (check (alignment-plan-anon-bytes p-q6-soa) => 448)
        (check (alignment-plan-zero-ulp-exact? p-q6-soa) => #t)
        (check (alignment-plan-mode p-q6-zc) => 'zc-funnel-shift)
        (check (alignment-plan-anon-bytes p-q6-zc) => 0)
        (check (alignment-plan-mode p-q6-cld) => 'zc-funnel-shift)
        (check (alignment-plan-mode p-q6-bad) => 'zc-funnel-shift)
        (check (alignment-plan-mode p-iq-soa) => 'hot-tier-soa)
        (check (alignment-plan-active-sb-bytes p-iq-soa) => 144)
        (check (alignment-plan-anon-bytes p-iq-soa) => 288)
        (check (alignment-plan-burst-q4-lanes p-iq-soa) => 32)
        (check (alignment-plan-mode p-iq-zc) => 'zc-funnel-shift)
        (check (alignment-plan-burst-q4-lanes p-iq-zc) => 18)
        (check (alignment-plan-tg-sram-bytes p-iq-zc) => 1152))
      (check-exception (select-quant-alignment-mode 'q8_0 256 #t 4096) true)
      ;; Router epilogue SRAM formula: 4 * (H + E + 8) <= 16 KiB
      (check (router-epilogue-sram-bytes 2048 128) => 8736)
      (check (fx<= (router-epilogue-sram-bytes 2048 128) +router-epilogue-sram-limit-bytes+) => #t))

    (test-case "Bijective 0-ULP Q6_K and IQ4_XS SoA repack/unpack round-trips bit-identically"
      (let* ((raw-q6  (%make-pattern-u8 (fx* 3 +q6k-raw-sb-bytes+) 11))
             (soa-q6  (repack-q6k-to-soa raw-q6))
             (back-q6 (unpack-q6k-from-soa soa-q6))
             (raw-iq  (%make-pattern-u8 (fx* 3 +iq4xs-raw-sb-bytes+) 29))
             (soa-iq  (repack-iq4xs-to-soa raw-iq))
             (back-iq (unpack-iq4xs-from-soa soa-iq)))
        (check (u8vector-length soa-q6) => (fx* 3 +q6k-soa-sb-bytes+))
        (check (equal? back-q6 raw-q6) => #t)
        (check (u8vector-length soa-iq) => (fx* 3 +iq4xs-soa-sb-bytes+))
        ;; Verify IQ4_XS SoA puts qs[0..127] at offset 0 and header[0..7] at offset 128
        (check (u8vector-ref soa-iq 0) => (u8vector-ref raw-iq 8))
        (check (u8vector-ref soa-iq 128) => (u8vector-ref raw-iq 0))
        (check (equal? back-iq raw-iq) => #t))
      (check-exception (repack-q6k-to-soa (make-u8vector 10 0)) true)
      (check-exception (unpack-q6k-from-soa (make-u8vector 10 0)) true)
      (check-exception (repack-iq4xs-to-soa (make-u8vector 10 0)) true)
      (check-exception (unpack-iq4xs-from-soa (make-u8vector 10 0)) true))

    (test-case "Page-order MoE coalescing deduplicates expert DRAM reads and sorts monotonically"
      (check (classify-micro-bucket-kind 1) => 'm1)
      (check (classify-micro-bucket-kind 2) => 'm2)
      (check (classify-micro-bucket-kind 4) => 'm4)
      (check (classify-micro-bucket-kind 8) => 'm8)
      (check (classify-micro-bucket-kind 9) => 'amx16)
      ;; 4 tokens x top-k=4 = 16 pairs over 4 experts with out-of-order & tied page addrs
      (let* ((eids  (u32vector 3 1 2 0  3 2 1 0  1 3 0 2  2 0 3 1))
             (pages (u32vector 500 200 200 100)) ;; eid=1 and eid=2 tie on page 200
             (plan  (coalesce-wave-experts-page-order 4 4 eids pages))
             (bkts  (coalesced-wave-plan-buckets plan)))
        (check (coalesced-wave-plan-total-pairs plan) => 16)
        (check (coalesced-wave-plan-unique-active-experts plan) => 4)
        (check (coalesced-wave-plan-dram-reads-saved plan) => 12)
        (check (coalesced-wave-plan-page-order-monotonic? plan) => #t)
        ;; Exact ascending page order with expert-id tie-break: 3(100), 1(200), 2(200), 0(500)
        (check (map moe-micro-bucket-expert-id bkts) => '(3 1 2 0))
        (check (map moe-micro-bucket-bucket-kind bkts) => '(m4 m4 m4 m4))))

    (test-case "Cauchy-Schwarz spherical cone pruning retains exact argmax cone and prunes dominated cones"
      ;; Vocab=4, hidden-dim=2, n-cones=2:
      ;;   Cone 0 rows: (10, 0), (10, 0) -> mu=(10,0), R=0
      ;;   Cone 1 rows: (-10, 0), (-10, 0) -> mu=(-10,0), R=0
      ;; Query h=(1, 0), tau=5.0 -> Cone 0 UB=10.001 >= 5.0 (active), Cone 1 UB=-9.999 < 5.0 (pruned!)
      (let* ((w   (f32vector 10.0 0.0  10.0 0.0  -10.0 0.0  -10.0 0.0))
             (idx (build-spherical-cone-index w 4 2 2 0.001))
             (h   (f32vector 1.0 0.0  0.5 0.0))
             (tau (f32vector 5.0 4.0))
             (res (prune-lmhead-cones-cauchy-schwarz idx h 2 tau)))
        (check (spherical-cone-index-n-cones idx) => 2)
        (check (spherical-cone-index-rows-per-cone idx) => 2)
        (check (cone-prune-result-active-cones res) => 1)
        (check (cone-prune-result-pruned-cones res) => 1)
        (check (u32vector-ref (cone-prune-result-active-mask res) 0) => 1)
        (check (u32vector-ref (cone-prune-result-active-mask res) 1) => 0)
        (check (fl= (cone-prune-result-dram-saved-ratio res) 0.5) => #t)
        (check (fl= (cone-prune-result-seed-tau res) 4.0) => #t)))

    (test-case "Online CEGAR surgical plan preserves 0L prefix recompute and POO prototype contract"
      (let ((p (plan-cegar-surgical-refinement 8 #b00000101 18 32))
            (z (plan-cegar-surgical-refinement 0 0 18 18)))
        (check (cegar-surgical-plan-dirty-slots p) => '(0 2))
        (check (cegar-surgical-plan-dirty-count p) => 2)
        (check (cegar-surgical-plan-clean-count p) => 6)
        (check (cegar-surgical-plan-tail-layers p) => 14)
        (check (cegar-surgical-plan-prefix-recomp p) => 0)
        (check (cegar-surgical-plan-gemv-bucket-kind p) => 'm2)
        (check (fl= (cegar-surgical-plan-tail-slot-ratio p) 0.25) => #t)
        (check (cegar-surgical-plan-tail-layers z) => 0)
        (check (fl= (cegar-surgical-plan-tail-slot-ratio z) 0.0) => #t))
      (check (.@ LosslessGemvCegarPlanner. feature-name) => 'lossless-gemv-cegar-planner)
      (check (.@ LosslessGemvCegarPlanner. zero-ffi-imports?) => #t))))
