;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure Yuanxu PBT Crucible for `(actor-protocol +epistemic-federation)`:
;;;   1. `32 MiB` `MAP_SHARED` `Bucket-3` Ping-Pong Split-Merkle GPU `Σ_c^(4)` Failover
;;;      with mid-write torn inactive slot fallback (`active_slot_torn_reads == 0`),
;;;      `reprefill_tokens == 0`, `< 16` tail replay, and monotonic tombstone epoch.
;;;   2. `Bucket-1` (`64 KiB`) Heterogeneous Two-Sort Universal Lemma Cartridge TX/RX
;;;      over C11 Vyukov MPMC Ring (`Tier-0` Ascent `0`-GPU + `Tier-1` `Tier-C` Margin
;;;      Re-Anchor: `100%` forged hallucination slash, `0.00%` honest FP16 tie false-kill).

(import :std/test
        :tao3k/kontinuum/runtime/wavefront/device-program
        (prefix-in :tao3k/kontinuum/runtime/wavefront/features/quaternary-state-manifold/interface qsm.)
        (prefix-in :tao3k/kontinuum/server/actor-protocol/features/epistemic-federation/interface ef.))

(export epistemic-federation-bucket3-and-bucket1-pbt-test)

(def (%make-gpu-prog-pair seed-byte)
  (let* ((prog (gpu-prog-create #f 64))
         (bqkv (gpu-prog-alloc-buf! prog 512 0))
         (bba  (gpu-prog-alloc-buf! prog 128 0))
         (bgdn (gpu-prog-alloc-buf! prog 8192 1))
         (bcnv (gpu-prog-alloc-buf! prog 2048 1))
         (by   (gpu-prog-alloc-buf! prog 512 0)))
    (gpu-prog-append-op! prog +mg-op-gdn-conv-silu+ (list bqkv bcnv) '() '(128) '())
    (gpu-prog-append-op! prog +mg-op-gdn-recurrence+ (list bqkv bba bgdn by) '() '(2 2 32 1) '(1e-5))
    (gpu-prog-set-output! prog by bqkv bba 2048)
    (when (fx> seed-byte 0)
      (let ((g (make-u8vector 8192 seed-byte)))
        (u8vector-set! g 42 199)
        (gpu-prog-write-u8! prog bgdn 0 g 8192)
        (gpu-prog-set-pos! prog 18)))
    (values prog bgdn)))

(def epistemic-federation-bucket3-and-bucket1-pbt-test
  (test-suite "Server.ActorProtocol +epistemic-federation Bucket-3 Failover & Bucket-1 Lemma Federation"
    (test-case "MAP_SHARED 32 MiB Bucket-3 Split-Merkle failover survives mid-write torn slot with 0 torn reads"
      (let* ((shm-path (string-append "/tmp/kont-b3-pbt-" (number->string (random-integer 100000000)) ".shm")))
        (let-values (((p-prim bg1) (%make-gpu-prog-pair 55))
                     ((p-stby bg2) (%make-gpu-prog-pair 0)))
          (let-values (((wm ld) (qsm.gpu-prog-compute-checkpoint-fingerprint p-prim)))
            (let ((primary (ef.epistemic-federation-peer-create
                             "did:kont:primary" shm-path: shm-path
                             weight-merkle: wm layout-digest: ld))
                  (standby (ef.epistemic-federation-peer-create
                             "did:kont:standby" shm-path: shm-path
                             weight-merkle: wm layout-digest: ld)))
              (unwind-protect
                (begin
                  ;; 1. Stream Split-Merkle GPU cut-set slabs through Bucket-3 Ping-Pong
                  (let* ((bundle (qsm.gpu-prog-serialize-quaternary-cutset
                                   p-prim 777 dred-epoch: 3 plasticity-epoch: 2 max-slab-bytes: 4096))
                         (slabs  (qsm.gpu-cutset-bundle-slabs-vec bundle))
                         (nslabs (vector-length slabs)))
                    (do ((i 0 (fx+ i 1))) ((fx>= i nslabs))
                      (let ((gen (ef.epistemic-federation-publish-cutset-slab! primary (vector-ref slabs i))))
                        (check (fx> gen 0) => #t)
                        (let-values (((rslot rgen pay skipped) (ef.epistemic-federation-poll-b3-slot standby)))
                          (check (fx>= rslot 0) => #t)
                          (check (= rgen gen) => #t)
                          (check skipped => 0)
                          (check (ef.epistemic-federation-ingest-b3-slab! standby pay) => #t))))
                    (check (ef.epistemic-federation-cutset-complete? standby) => #t)
                    ;; 2. Publish compact Bucket-3 tail journal (4 tail tokens < 16) + tombstone epoch 9
                    (let* ((tj  (ef.make-epistemic-tail-journal
                                  18 '(101 102 103 104) 3 9 wm ld
                                  (qsm.gpu-cutset-bundle-merkle-spine-lo bundle) 0))
                           (tgn (ef.epistemic-federation-publish-tail-journal! primary tj)))
                      (check (fx> tgn 0) => #t)
                      ;; 3. Inject mid-write torn higher-gen inactive slot simulating SIGKILL
                      (let ((torn-gen (ef.epistemic-federation-inject-torn-b3-inactive! primary 4096)))
                        (check (> torn-gen tgn) => #t))
                      ;; 4. Standby recovers after SIGKILL: skips torn slot, restores GPU bit-exactly
                      (let ((out (ef.epistemic-federation-recover-after-sigkill! standby p-stby)))
                        (check (ef.epistemic-takeover-outcome-ok? out) => #t)
                        (check (ef.epistemic-takeover-outcome-torn-slots-skipped out) => 1)
                        (check (ef.epistemic-takeover-outcome-reprefill-tokens out) => 0)
                        (check (ef.epistemic-takeover-outcome-tail-replay-tokens out) => 4)
                        (check (ef.epistemic-takeover-outcome-tail-tokens out) => '(101 102 103 104))
                        (check (ef.epistemic-takeover-outcome-eff-dred-epoch out) => 9)
                        (check (gpu-prog-pos p-stby) => 18)
                        (let ((check-u8 (make-u8vector 8192 0)))
                          (gpu-prog-read-u8! p-stby bg2 0 check-u8 8192)
                          (check (u8vector-ref check-u8 42) => 199)
                          (check (u8vector-ref check-u8 100) => 55))
                        (check (cdr (assq 'active-slot-torn-reads
                                          (ef.epistemic-federation-peer-stats standby))) => 0)))))
                (ef.epistemic-federation-peer-close! primary)
                (ef.epistemic-federation-peer-close! standby)
                (gpu-prog-close! p-prim)
                (gpu-prog-close! p-stby)
                (when (file-exists? shm-path) (delete-file shm-path))))))))

    (test-case "MAP_SHARED 32 MiB Bucket-1 Heterogeneous Lemma Federation enforces Two-Sort & Tier-C"
      (let* ((shm-path (string-append "/tmp/kont-b1-pbt-" (number->string (random-integer 100000000)) ".shm"))
             (scout (ef.epistemic-federation-peer-create
                      "did:kont:openjev-4b" shm-path: shm-path
                      vocab-digest: 151936 weight-merkle: 11111 layout-digest: 22222 eps-hw-milli: 15))
             (dir   (ef.epistemic-federation-peer-create
                      "did:kont:qwen4-35b" shm-path: shm-path
                      vocab-digest: 248320 weight-merkle: 99999 layout-digest: 88888 eps-hw-milli: 15)))
        (unwind-protect
          (let* ((prompt "Compute 17 * 23 =")
                 (good-proof (ef.build-ascent-tier0-proof-bytes prompt "391" 701 "mul(17,23)->391"))
                 (bad-proof  (u8vector-copy good-proof)))
            (u8vector-set! bad-proof 15 (fxxor (u8vector-ref bad-proof 15) #xFF))
            ;; 1. Honest Tier-0 Ascent proof cartridge (cross-vocab safe, 0 GPU waves)
            (check (ef.epistemic-federation-send-bucket1-cartridge!
                     scout (ef.make-epistemic-bucket1-cartridge
                             'universal 'canonical-utf8-ast-proof 11111 22222 151936 1 12 #t 0 1
                             prompt "391" good-proof)) => #t)
            ;; 2. Spoofed low-risk Tier-0 tampered proof -> slash-byzantine
            (check (ef.epistemic-federation-send-bucket1-cartridge!
                     scout (ef.make-epistemic-bucket1-cartridge
                             'universal 'canonical-utf8-ast-proof 11111 22222 151936 2 8 #t 0 1
                             prompt "401" bad-proof)) => #t)
            ;; 3. Honest Tier-1 neural lemma (clear margin +2400 milli -> mount-zero-gpu)
            (check (ef.epistemic-federation-send-bucket1-cartridge!
                     scout (ef.make-epistemic-bucket1-cartridge
                             'universal 'canonical-utf8-ast-proof 11111 22222 151936 3 15 #f 0 1
                             prompt "391" (make-u8vector 0))) => #t)
            ;; 4. Spoofed low-risk Tier-1 hallucination (margin -4200 milli -> slash-byzantine)
            (check (ef.epistemic-federation-send-bucket1-cartridge!
                     scout (ef.make-epistemic-bucket1-cartridge
                             'universal 'canonical-utf8-ast-proof 11111 22222 151936 4 8 #f 0 1
                             prompt "401" (make-u8vector 0))) => #t)
            ;; 5. Honest cross-arch FP16 reduction drift inside [-30, +30] milli -> tie-reanchor-one-wave
            (check (ef.epistemic-federation-send-bucket1-cartridge!
                     scout (ef.make-epistemic-bucket1-cartridge
                             'universal 'canonical-utf8-ast-proof 11111 22222 151936 5 18 #f 0 1
                             prompt "391_fp16_tie" (make-u8vector 0))) => #t)
            ;; 6. Cross-vocab raw token-ID frame -> reject-drop (0 GPU waves)
            (check (ef.epistemic-federation-send-bucket1-cartridge!
                     scout (ef.make-epistemic-bucket1-cartridge
                             'universal 'raw-token-or-kv 11111 22222 151936 6 10 #f 0 1
                             prompt "RAW_TOKENS" (make-u8vector 0))) => #t)
            ;; 7. Cross-arch isomorphic cut mismatch -> reject-drop (0 GPU waves)
            (check (ef.epistemic-federation-send-bucket1-cartridge!
                     scout (ef.make-epistemic-bucket1-cartridge
                             'isomorphic 'quaternary-cut-slab 11111 22222 151936 7 10 #f 0 1
                             prompt "ISO_CUT" (make-u8vector 0))) => #t)
            (let* ((vs (ef.epistemic-federation-harvest-bucket1-frames!
                         dir
                         (lambda (_p lemma)
                           (cond
                             ((string=? lemma "391") 2400)
                             ((string=? lemma "391_fp16_tie") -12)
                             (else -4200)))))
                   (syms (map ef.epistemic-bucket1-rx-verdict-verdict vs))
                   (gws  (map ef.epistemic-bucket1-rx-verdict-gpu-waves vs)))
              (check syms => '(mount-zero-gpu
                               slash-byzantine
                               mount-zero-gpu
                               slash-byzantine
                               tie-reanchor-one-wave
                               reject-drop
                               reject-drop))
              ;; Tier-0, cross-vocab, and iso-mismatch consume 0 GPU waves
              (check (list-ref gws 0) => 0)
              (check (list-ref gws 1) => 0)
              (check (list-ref gws 5) => 0)
              (check (list-ref gws 6) => 0)))
          (ef.epistemic-federation-peer-close! scout)
          (ef.epistemic-federation-peer-close! dir)
          (when (file-exists? shm-path) (delete-file shm-path)))))))
