;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Decode Cascade End-to-End Integration & 5x Deterministic Repeatability
;;; Suite for Non-Prefix `EpistemicTraceJit.` + Byzantine `< 256 B` Gossip
;;; (`t/integration/server/epistemic-trace-jit-cascade-test.ss`).

(import :std/test
        :tao3k/kontinuum/runtime/epistemic-collapse/epistemic-trace-jit
        :tao3k/kontinuum/runtime/wave-compiler/dynamic-pipeline
        :tao3k/kontinuum/server/scheduler-plane/features/speculative-cascade/spec-wave-cascade)

(export epistemic-trace-jit-live-cascade-test)

(def (%s32-slice->list (v : :s32vector) (n : :fixnum))
  (let lp ((i 0) (acc '()))
    (if (fx>= i n)
      (reverse acc)
      (lp (fx+ i 1) (cons (s32vector-ref v i) acc)))))

(def epistemic-trace-jit-live-cascade-test
  (test-suite "Live Speculative Cascade Non-Prefix Epistemic Trace-JIT & Gossip E2E"
    (test-case "live cascade serves relocatable gossip cartridge after context compaction (zero prefix, 1W == 8W fanout)"
      (reset-spec-memo-index!)
      (let* ((mdig-local  #x5157454E34303031)
             (mdig-alien  #x47454D4D41343039)
             (anchor      (u32vector 501 502 503 504 505 506))
             (macro-span  (u32vector 9001 9002 9003 9004 9005 9006 9007 9008 9009 9010 9011 9012))
             ;; Peer node warms up a k-anonymous cartridge (`k >= 8`) and exports `< 256 B` gossip frame.
             (peer-jit    (create-epistemic-trace-jit
                            model-fingerprint: mdig-local
                            anchor-window: 6
                            promote-hits: 2))
             (_warm       (let lp ((k 0))
                            (when (fx< k 9)
                              (trace-jit-record-verified-span! peer-jit anchor macro-span session-id: k)
                              (lp (fx+ k 1)))))
             (ah          (trace-jit-anchor-hash anchor 6))
             (cart        (hash-get (epistemic-trace-jit-active peer-jit) ah))
             (frame       (trace-jit-encode-gossip-frame mdig-local cart))
             (out         (make-s32vector 32 0)))
        (check (<= (u8vector-length frame) 256) => #t)

        ;; 1. Fail-closed Byzantine rejection on live cascade admission:
        ;;    (a) Cross-model fingerprint mismatch
        (let-values (((ok? reason) (spec-cascade-admit-trace-gossip! mdig-alien frame)))
          (check ok? => #f)
          (check reason => 'model-fingerprint-mismatch))
        ;;    (b) Tampered integrity seal
        (let ((bad-seal (u8vector-copy frame)))
          (u8vector-set! bad-seal 29 (bitwise-xor (u8vector-ref bad-seal 29) #xFF))
          (let-values (((ok? reason) (spec-cascade-admit-trace-gossip! mdig-local bad-seal)))
            (check ok? => #f)
            (check reason => 'seal-integrity-mismatch)))
        ;;    (c) Oversized > 256 B frame
        (let ((oversized (make-u8vector 260 0)))
          (let-values (((ok? reason) (spec-cascade-admit-trace-gossip! mdig-local oversized)))
            (check ok? => #f)
            (check reason => 'invalid-frame-size)))
        ;;    (d) Insufficient k-anonymity (`k = 2 < 8`)
        (let* ((low-k-cart (make-trace-cartridge ah macro-span 2 2 0 1 #f #f))
               (low-k-pkt  (trace-jit-encode-gossip-frame mdig-local low-k-cart)))
          (let-values (((ok? reason) (spec-cascade-admit-trace-gossip! mdig-local low-k-pkt)))
            (check ok? => #f)
            (check reason => 'insufficient-k-anonymity)))

        ;; 2. Valid Byzantine gossip frame admitted into live cascade (memo-tree is empty!).
        (let ((g0 (spec-trace-jit-gossip-admitted-count))
              (h0 (spec-trace-jit-hits-count)))
          (let-values (((ok? reason) (spec-cascade-admit-trace-gossip! mdig-local frame)))
            (check ok? => #t)
            (check reason => 'admitted)
            (check (fx> (spec-trace-jit-gossip-admitted-count) g0) => #t))

          ;; 3. Post-compaction lookup: brand-new unrelated prefix [7777, 8888, 9999] + local anchor!
          ;;    Prefix cache & memo-tree miss (0% hit), live Trace-JIT fires and drafts all 12 tokens!
          (let* ((post-compact-hist (s32vector 7777 8888 9999 501 502 503 504 505 506))
                 (slab (create-cascade-worker-slab -1))
                 (nw (spec-cascade-propose-drafts-with-slab!
                       slab "req-post-compact" #f #f 0 #f -1 506 2 16 0
                       post-compact-hist 9 #f mdig-local 1 out)))
            (check nw => 12)
            (check (%s32-slice->list out nw)
                   => '(9001 9002 9003 9004 9005 9006 9007 9008 9009 9010 9011 9012))
            (check (fx> (spec-trace-jit-hits-count) h0) => #t))

          ;; 4. 5x deterministic repeatability + 1W == 8W concurrent Chase-Lev fanout parity
          (let* ((R 16)
                 (stride 16)
                 (jobs (make-vector R #f))
                 (post-h (s32vector 4242 501 502 503 504 505 506))
                 (ref-flat (make-s32vector (fx* R stride) 0))
                 (ref-lens (make-s32vector R 0)))
            (let jlp ((i 0))
              (when (fx< i R)
                (vector-set! jobs i (vector (string-append "req-" (number->string i))
                                            #f -1 506 16 0 post-h 7))
                (jlp (fx+ i 1))))
            (check (spec-cascade-propose-wave-fanout!
                     jobs #f #f 0 2 #f mdig-local 1 ref-flat ref-lens stride 1)
                   => R)
            (let rlp ((run 0))
              (when (fx< run 5)
                (let ((out8 (make-s32vector (fx* R stride) 0))
                      (len8 (make-s32vector R 0)))
                  (check (spec-cascade-propose-wave-fanout!
                           jobs #f #f 0 2 #f mdig-local 1 out8 len8 stride 8)
                         => R)
                  (let clp ((i 0))
                    (when (fx< i R)
                      (check (s32vector-ref len8 i) => 12)
                      (check (s32vector-ref len8 i) => (s32vector-ref ref-lens i))
                      (let klp ((k 0))
                        (when (fx< k 12)
                          (check (s32vector-ref out8 (fx+ (fx* i stride) k))
                                 => (s32vector-ref ref-flat (fx+ (fx* i stride) k)))
                          (klp (fx+ k 1))))
                      (clp (fx+ i 1)))))
                (rlp (fx+ run 1)))))

          ;; 5. Live commit recording warms up & exports a new local cartridge via `spec-cascade-record-committed!`
          (let* ((span-hist (s32vector 611 612 613 614 615 616 8101 8102 8103 8104 8105 8106))
                 (loc-anc   (u32vector 611 612 613 614 615 616)))
            (check (spec-cascade-record-committed! mdig-local 1 span-hist 12) => #t)
            (check (spec-cascade-record-committed! mdig-local 1 span-hist 12) => #t)
            (let ((exported (spec-cascade-export-trace-gossip mdig-local loc-anc)))
              (check (u8vector? exported) => #t)
              (check (<= (u8vector-length exported) 256) => #t))))
        (reset-spec-memo-index!)))))
