;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure Yuanxu PBT Crucible for Live GPU `Σ_c^(4)` Split-Merkle Cut-Set Codec
;;; (`runtime/wavefront/features/quaternary-state-manifold/cutset-codec.ss`).

(import :std/test
        :tao3k/kontinuum/runtime/wavefront/device-program
        (prefix-in :tao3k/kontinuum/runtime/wavefront/features/quaternary-state-manifold/interface qsm.))

(export bucket3-gpu-cutset-codec-pbt-test)

(def (%make-synth-hybrid-prog seed-byte)
  (let* ((prog (gpu-prog-create #f 128))
         (bqkv (gpu-prog-alloc-buf! prog 1024 0))
         (bba  (gpu-prog-alloc-buf! prog 256 0))
         (bgdn (gpu-prog-alloc-buf! prog 16384 1))
         (bcnv (gpu-prog-alloc-buf! prog 4096 1))
         (by   (gpu-prog-alloc-buf! prog 1024 0))
         (bq   (gpu-prog-alloc-buf! prog 1024 0))
         (bkvk (gpu-prog-alloc-buf! prog (* 128 16 2) 2))
         (bkvv (gpu-prog-alloc-buf! prog (* 128 16 2) 2))
         (bs32 (gpu-prog-alloc-buf! prog (* 4 16 4) 1))
         (bao  (gpu-prog-alloc-buf! prog 1024 0))
         (bepi (gpu-prog-alloc-buf! prog 64 0)))
    (gpu-prog-append-op! prog +mg-op-gdn-conv-silu+ (list bqkv bcnv) '() '(256) '())
    (gpu-prog-append-op! prog +mg-op-gdn-recurrence+ (list bqkv bba bgdn by) '() '(4 4 32 1) '(1e-5))
    (gpu-prog-append-op! prog +mg-op-gqa-attn+ (list bq bkvk bkvv bao bs32 bepi) '() '(4 2 8 0 0 0 4) '(0.35))
    (gpu-prog-set-output! prog by bq bba 1024)
    (let ((gdn-u8 (make-u8vector 16384 seed-byte))
          (cnv-u8 (make-u8vector 4096 (fxand (fx+ seed-byte 17) 255)))
          (kvk-u8 (make-u8vector (* 20 16 2) (fxand (fx+ seed-byte 33) 255)))
          (kvv-u8 (make-u8vector (* 20 16 2) (fxand (fx+ seed-byte 49) 255)))
          (s32-u8 (make-u8vector (* 1 16 4) (fxand (fx+ seed-byte 65) 255))))
      (when (fx> seed-byte 0)
        (u8vector-set! gdn-u8 0 11)
        (u8vector-set! gdn-u8 16383 222)
        (gpu-prog-write-u8! prog bgdn 0 gdn-u8 16384)
        (gpu-prog-write-u8! prog bcnv 0 cnv-u8 4096)
        (let ((stg (gpu-prog-alloc-raw-buf! prog (* 20 16 2) 0)))
          (gpu-prog-write-u8! prog stg 0 kvk-u8 (* 20 16 2))
          (gpu-prog-copy-buf! prog stg 0 prog bkvk 0 (* 20 16 2))
          (gpu-prog-write-u8! prog stg 0 kvv-u8 (* 20 16 2))
          (gpu-prog-copy-buf! prog stg 0 prog bkvv 0 (* 20 16 2))
          (gpu-prog-free-buf! prog stg))
        (gpu-prog-write-u8! prog bs32 0 s32-u8 (* 1 16 4))
        (gpu-prog-set-pos! prog 20)))
    (values prog bgdn bcnv bkvk bkvv bs32)))

(def bucket3-gpu-cutset-codec-pbt-test
  (test-suite "Wavefront GPU Quaternary Split-Merkle Cut-Set Codec & Lean Laws"
    (test-case "Split-Merkle slab admissibility, Ping-Pong takeover & Tier-C verdict laws"
      ;; Ping-Pong inactive slot strictly disjoint from active slot
      (check (qsm.bucket3-inactive-pingpong-slot 0) => 1)
      (check (qsm.bucket3-inactive-pingpong-slot 1) => 0)
      (check (qsm.bucket3-split-merkle-slab-admissible? #t #t #t #t 0 1 0 4 4096 10 105) => #t)
      (check (qsm.bucket3-split-merkle-slab-admissible? #t #t #t #t 0 0 0 4 4096 10 105) => #f)
      (check (qsm.bucket3-split-merkle-slab-admissible? #t #t #t #t 0 1 0 4 8388545 10 105) => #f)
      ;; Torn higher-gen slot 1 falls back cleanly to intact slot 0
      (check (qsm.bucket3-pingpong-takeover-select #t #f 5 6) => 1)
      (check (qsm.bucket3-pingpong-takeover-select #f #t 7 6) => 2)
      (check (qsm.bucket3-pingpong-takeover-select #t #t 5 6) => 2)
      (check (qsm.bucket3-pingpong-takeover-select #f #f 5 6) => 0)
      ;; Tail replay < 16 & monotonic tombstone epoch join
      (let ((p (qsm.bucket3-failover-replay-plan #t #t #t 40 44 3 9 16)))
        (check (fx> p 0) => #t)
        (check (fxquotient (fx- p 1) 256) => 9)
        (check (fxmodulo (fx- p 1) 256) => 4))
      (check (qsm.bucket3-failover-replay-plan #t #t #t 40 56 3 9 16) => 0)
      ;; Bucket-1 Two-Sort Firewall + Tier-C Byzantine re-anchor
      (check (qsm.bucket1-heterogeneous-cartridge-verdict #t 1 512 #t 10 105 #f #f #f #f (+ qsm.+kgs4-margin-bias+ 500) 15) => 0)
      (check (qsm.bucket1-heterogeneous-cartridge-verdict #t 0 512 #t 8 105 #f #f #f #f (- qsm.+kgs4-margin-bias+ 200) 15) => 3)
      (check (qsm.bucket1-heterogeneous-cartridge-verdict #t 0 512 #t 12 105 #f #f #f #f (- qsm.+kgs4-margin-bias+ 12) 15) => 2)
      (check (qsm.bucket1-heterogeneous-cartridge-verdict #t 0 512 #t 12 105 #f #f #f #f (+ qsm.+kgs4-margin-bias+ 120) 15) => 1))

    (test-case "Live GPU cut-set Split-Merkle serialize -> multi-slab restore is bit-exact and tamper-proof"
      (let-values (((p-src bg1 bc1 bk1 bv1 bs1) (%make-synth-hybrid-prog 77))
                   ((p-dst bg2 bc2 bk2 bv2 bs2) (%make-synth-hybrid-prog 0)))
        (unwind-protect
          (let* ((bundle (qsm.gpu-prog-serialize-quaternary-cutset
                           p-src 999 dred-epoch: 5 plasticity-epoch: 3 max-slab-bytes: 8192))
                 (slabs  (qsm.gpu-cutset-bundle-slabs-vec bundle)))
            (check (fx>= (vector-length slabs) 3) => #t)
            (check (qsm.gpu-cutset-bundle-cut-pos bundle) => 20)
            (let ((rep (qsm.gpu-cutset-reassemble-and-restore! p-dst slabs)))
              (check (qsm.gpu-cutset-restore-report-ok? rep) => #t)
              (check (qsm.gpu-cutset-restore-report-cut-pos rep) => 20)
              (check (qsm.gpu-cutset-restore-report-dred-epoch rep) => 5)
              (check (qsm.gpu-cutset-restore-report-next-in-tok rep) => 999)
              (check (gpu-prog-pos p-dst) => 20)
              ;; Bit-exact Metal/UMA buffer restoration across GDN, Conv1D, KV, and kv-s32
              (let ((gdn-out (make-u8vector 16384 0))
                    (kvk-out (make-u8vector (* 20 16 2) 0))
                    (stg     (gpu-prog-alloc-raw-buf! p-dst (* 20 16 2) 0)))
                (gpu-prog-read-u8! p-dst bg2 0 gdn-out 16384)
                (gpu-prog-copy-buf! p-dst bk2 0 p-dst stg 0 (* 20 16 2))
                (gpu-prog-read-u8! p-dst stg 0 kvk-out (* 20 16 2))
                (gpu-prog-free-buf! p-dst stg)
                (check (u8vector-ref gdn-out 0) => 11)
                (check (u8vector-ref gdn-out 500) => 77)
                (check (u8vector-ref gdn-out 16383) => 222)
                (check (u8vector-ref kvk-out 10) => (fxand (fx+ 77 33) 255))))
            ;; Tampering a single byte in slab 1 is rejected fail-closed
            (let* ((bad-slabs (vector-copy slabs))
                   (s1        (u8vector-copy (vector-ref slabs 1))))
              (u8vector-set! s1 100 (fxxor (u8vector-ref s1 100) #xFF))
              (vector-set! bad-slabs 1 s1)
              (let ((brep (qsm.gpu-cutset-reassemble-and-restore! p-dst bad-slabs)))
                (check (qsm.gpu-cutset-restore-report-ok? brep) => #f)
                (check (qsm.gpu-cutset-restore-report-status brep) => 'bad-slab-integrity))))
          (gpu-prog-close! p-src)
          (gpu-prog-close! p-dst))))))
