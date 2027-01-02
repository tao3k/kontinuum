;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure branch-complete PBT for EAGLE-3 KEG3 Binary Codec, Unified-Memory
;;; Budget Guard, Hidden Tap Discovery, FR-Spec Shortlist & Rollout Topology
;;; (`runtime/epistemic-collapse/eagle-keg3-codec.ss`).

(import :std/test
        (only-in :clan/poo/object .@ .call)
        :tao3k/kontinuum/runtime/wavefront/device-program
        :tao3k/kontinuum/runtime/wavefront/graph-dispatch-encoder
        :tao3k/kontinuum/runtime/epistemic-collapse/eagle-keg3-codec)

(export eagle-keg3-codec-pure-pbt-test)

(def (%put-u32-le! u off v)
  (u8vector-set! u off (bitwise-and v #xFF))
  (u8vector-set! u (+ off 1) (bitwise-and (arithmetic-shift v -8) #xFF))
  (u8vector-set! u (+ off 2) (bitwise-and (arithmetic-shift v -16) #xFF))
  (u8vector-set! u (+ off 3) (bitwise-and (arithmetic-shift v -24) #xFF)))

(def (%mk-keg3-bytes H I-d qtype n-q n-kv hd rope fcnt eps flags)
  (let* ((tot (eagle-keg3-file-bytes H I-d qtype n-q n-kv hd fcnt flags))
         (u   (make-u8vector tot 0)))
    (%put-u32-le! u 0  +eagle-keg3-magic+)
    (%put-u32-le! u 4  1)
    (%put-u32-le! u 8  H)
    (%put-u32-le! u 12 I-d)
    (%put-u32-le! u 16 qtype)
    (%put-u32-le! u 20 n-q)
    (%put-u32-le! u 24 n-kv)
    (%put-u32-le! u 28 hd)
    (%put-u32-le! u 32 rope)
    (%put-u32-le! u 36 fcnt)
    (%put-u32-le! u 40 eps)
    (%put-u32-le! u 44 flags)
    (let ((off (+ +eagle-keg3-header-bytes+
                  (eagle-keg3-payload-bytes H I-d qtype n-q n-kv hd flags))))
      (do ((i 0 (+ i 1))) ((>= i fcnt) u)
        (%put-u32-le! u (+ off (* i 4)) (+ 100 (* i 7)))))))

(def (%mk-mock-prog ops-list)
  (let ((ops-vec (list->vector ops-list)))
    (make-gpu-program
      #f #f 4096 32000 0
      (make-vector 16 0) (make-vector 16 0) (make-vector 16 0) 16
      '#() 0 '() ops-vec #f
      -1 -1 -1 -1 -1 -1 -1 0
      (make-hash-table) (make-hash-table)
      #f '() '#() '#() -1 -1 -1
      #f 0 0 (make-s32vector 1 0) (make-hash-table)
      #f #f 0.0 #f
      (make-u32vector 1 0) (make-u8vector 64 0) (make-u32vector 1 0)
      (make-f32vector 1 0.0) (make-u32vector 20 0)
      #f 1 -1 (make-u32vector 64 0) #f #f '#() (make-u32vector 1 0)
      -1 -1 -1 0 0 #f #f 1 1 1 0)))

(def (%mk-op kind pairs)
  (let ((u (make-u32vector +gpu-op-meta-u32s+ 0)))
    (u32vector-set! u 0 kind)
    (for-each (lambda (kv) (u32vector-set! u (car kv) (cdr kv))) pairs)
    u))

(def eagle-keg3-codec-pure-pbt-test
  (test-suite "EAGLE-3 KEG3 Binary Codec, UMA Budget Guard & Rollout Topology Pure PBT"

    (test-case "eagle-read-u32-le, qrow-bytes, payload/kv/file sizes, and invalid guards"
      (let ((u (make-u8vector 8 0)))
        (%put-u32-le! u 0 #x3347454B)
        (%put-u32-le! u 4 #x12345678)
        (check (eagle-read-u32-le u 0) => +eagle-keg3-magic+)
        (check (eagle-read-u32-le u 4) => #x12345678))
      (check (eagle-qrow-bytes 128 +eagle-dt-q4-0+) => 72)
      (check (eagle-qrow-bytes 128 +eagle-dt-q8-0+) => 136)
      (check (eagle-qrow-bytes 128 99) => 0)
      (let ((p-in   (eagle-keg3-payload-bytes 128 256 +eagle-dt-q4-0+ 4 2 32 0))
            (p-dir  (eagle-keg3-payload-bytes 128 256 +eagle-dt-q4-0+ 4 2 32 +eagle-flag-direct-2h-qkv+))
            (p-low  (eagle-keg3-payload-bytes 128 256 +eagle-dt-q8-0+ 4 2 32 +eagle-flag-lowrank-bottleneck+)))
        (check (> p-in 0) => #t)
        (check (> p-dir 0) => #t)
        (check (not (= p-in p-dir)) => #t)
        (check (> p-low p-in) => #t)
        ;; Invalid parameters fail closed to 0
        (check (eagle-keg3-payload-bytes 0 256 +eagle-dt-q4-0+ 4 2 32 0) => 0)
        (check (eagle-keg3-payload-bytes 128 0 +eagle-dt-q4-0+ 4 2 32 0) => 0)
        (check (eagle-keg3-payload-bytes 128 256 +eagle-dt-q4-0+ 5 2 32 0) => 0)
        (check (eagle-keg3-payload-bytes 128 256 +eagle-dt-q4-0+ 4 2 160 0) => 0)
        (check (eagle-keg3-payload-bytes 130 256 +eagle-dt-q4-0+ 4 2 32 0) => 0)
        (check (eagle-keg3-payload-bytes 128 256 +eagle-dt-q6-k+ 4 2 32 0) => 0)
        ;; KV & file bytes
        (check (eagle-draft-kv-bytes 2 128 4096) => (* 2 (+ 4096 16) 2 128 4))
        (check (eagle-draft-kv-bytes 0 128 4096) => 0)
        (check (eagle-draft-kv-bytes 2 0 4096) => 0)
        (check (eagle-draft-kv-bytes 2 128 0) => 0)
        (check (eagle-keg3-file-bytes 128 256 +eagle-dt-q4-0+ 4 2 32 4 0)
               => (+ +eagle-keg3-header-bytes+ p-in 16))
        (check (eagle-keg3-file-bytes 128 256 +eagle-dt-q4-0+ 4 2 32 -1 0) => 0)
        (check (eagle-keg3-file-bytes 128 256 +eagle-dt-q4-0+ 4 2 32 (+ +eagle-frspec-freq-cap+ 1) 0) => 0)))

    (test-case "eagle-keg3-parse-header, extract-frspec-u32, budget guard, and PSO mapping"
      (let* ((u-ok (%mk-keg3-bytes 128 256 +eagle-dt-q4-0+ 4 2 32 0 4 0 0))
             (hdr  (eagle-keg3-parse-header u-ok 128)))
        (check (eagle-keg3-header? hdr) => #t)
        (check (eagle-keg3-header-H hdr) => 128)
        (check (eagle-keg3-header-I-d hdr) => 256)
        (check (eagle-keg3-header-rope-u32 hdr) => #x49742400)
        (check (eagle-keg3-header-eps-u32 hdr) => #x358637BD)
        (check (eagle-keg3-header-frspec-cnt hdr) => 4)
        (let* ((off (+ +eagle-keg3-header-bytes+ (eagle-keg3-header-weight-bytes hdr)))
               (fr  (eagle-keg3-extract-frspec-u32 u-ok off 4)))
          (check (u32vector-length fr) => 4)
          (check (u32vector-ref fr 0) => 100)
          (check (u32vector-ref fr 3) => 121))
        ;; Rejections: short buffer, H mismatch, bad magic, bad fmt, truncated payload
        (check (eagle-keg3-parse-header (make-u8vector 16 0) 128) => #f)
        (check (eagle-keg3-parse-header u-ok 256) => #f)
        (let ((u-bad (u8vector-copy u-ok)))
          (%put-u32-le! u-bad 0 #x11223344)
          (check (eagle-keg3-parse-header u-bad 128) => #f))
        (let ((u-fmt (u8vector-copy u-ok)))
          (%put-u32-le! u-fmt 4 2)
          (check (eagle-keg3-parse-header u-fmt 128) => #f))
        (check (eagle-keg3-parse-header (subu8vector u-ok 0 (- (u8vector-length u-ok) 4)) 128) => #f))
      ;; Explicit non-zero rope/eps + direct-2h
      (let* ((u-d2 (%mk-keg3-bytes 128 256 +eagle-dt-q8-0+ 4 2 32 #x461C4000 0 #x3727C5AC +eagle-flag-direct-2h-qkv+))
             (h2   (eagle-keg3-parse-header u-d2 128)))
        (check (eagle-keg3-header? h2) => #t)
        (check (eagle-keg3-header-rope-u32 h2) => #x461C4000)
        (check (eagle-keg3-header-eps-u32 h2) => #x3727C5AC))
      ;; 110 MiB UMA budget guard exact boundary
      (check (eagle-budget-admissible? (- +eagle-max-extra-ram-bytes+ 262144) 262144) => #t)
      (check (eagle-budget-admissible? (+ (- +eagle-max-extra-ram-bytes+ 262144) 1) 262144) => #f)
      (check (eagle-budget-admissible? -1 0) => #f)
      (check (eagle-budget-admissible? 0 -1) => #f)
      ;; FR-Spec PSO mapping
      (check (eagle-frspec-pso-name +eagle-dt-q4-0+) => "mg_eagle_frspec_q4_0_b1")
      (check (eagle-frspec-pso-name +eagle-dt-q6-k+) => "mg_eagle_frspec_q6_k_b1")
      (check (eagle-frspec-pso-name +eagle-dt-q8-0+) => "mg_eagle_frspec_q8_0_b1")
      (check (eagle-frspec-pso-name 99) => #f))

    (test-case "discover-eagle-hidden-taps and discover-eagle-output-norm scan mock gpu-program"
      (let* ((ops (list
                    (%mk-op +mg-op-embed+ '((1 . 1) (9 . 10) (17 . 2) (25 . 256) (33 . #x40000000)))
                    (%mk-op +mg-op-rmsnorm-add+ '((2 . 2)))
                    (%mk-op +mg-op-merge-norm-scale+ '((3 . 3)))
                    (%mk-op +mg-op-residual-add+ '((1 . 4)))
                    (%mk-op +mg-op-hc-post-inject+ '((1 . 5)))
                    (%mk-op +mg-op-rmsnorm+ '((2 . 6) (9 . 44) (17 . 8) (33 . #x3727C5AC)))
                    (%mk-op +mg-op-lm-head-argmax+ '((1 . 6) (9 . 77) (17 . 14) (25 . 32000) (26 . 256) (33 . #x41F00000)))))
             (prog (%mk-mock-prog ops))
             (taps (discover-eagle-hidden-taps prog)))
        (check (eagle-hidden-taps-supported? taps) => #t)
        (check (eagle-hidden-taps-vocab-size taps) => 32000)
        (check (eagle-hidden-taps-hidden-dim taps) => 256)
        (check (eagle-hidden-taps-lm-wid taps) => 77)
        (check (eagle-hidden-taps-embed-wid taps) => 10)
        (check (eagle-hidden-taps-n-layers taps) => 2)
        (check (eagle-hidden-taps-tap-hi-bid taps) => 5)
        (let-values (((nw nd ne) (discover-eagle-output-norm prog taps)))
          (check nw => 44)
          (check nd => 8)
          (check ne => #x3727C5AC)))
      ;; Fallback when no residual ops exist
      (let* ((prog0 (%mk-mock-prog (list (%mk-op +mg-op-lm-head-argmax+
                                           '((1 . 3) (9 . 5) (17 . 2) (25 . 1000) (26 . 128))))))
             (t0 (discover-eagle-hidden-taps prog0)))
        (check (eagle-hidden-taps-supported? t0) => #t)
        (check (eagle-hidden-taps-tap-lo-op t0) => -1)
        (check (eagle-hidden-taps-tap-hi-bid t0) => 3)))

    (test-case "eagle-build-frspec-ids-u32 deduplicates ctx, freq-table, and backfills within cap"
      (let-values (((u1 n1) (eagle-build-frspec-ids-u32 20 (s32vector 5 9 5 -1 99 12) 10 (u32vector 15 12 18))))
        (check n1 => 10)
        ;; Most-recent ctx first: 12, 5, 9 (99 and -1 filtered, dup 5 skipped)
        (check (u32vector-ref u1 0) => 12)
        (check (u32vector-ref u1 1) => 5)
        (check (u32vector-ref u1 2) => 9)
        ;; Then freq-table: 15, 18 (12 already seen)
        (check (u32vector-ref u1 3) => 15)
        (check (u32vector-ref u1 4) => 18)
        ;; Then backfill starting at 0
        (check (u32vector-ref u1 5) => 0))
      (let-values (((u2 n2) (eagle-build-frspec-ids-u32 8 '(2 3 2) 6 (s32vector 7 3))))
        (check n2 => 6)
        (check (u32vector-ref u2 0) => 2)
        (check (u32vector-ref u2 1) => 3)
        (check (u32vector-ref u2 2) => 7))
      (let-values (((u3 n3) (eagle-build-frspec-ids-u32 5 '() 20 '(4 1))))
        (check n3 => 5)
        (check (u32vector-ref u3 0) => 4)
        (check (u32vector-ref u3 1) => 1)))

    (test-case "compile-eagle-rollout-plan and EagleEntropyTopologyPolicy enforce depth/slot bounds and bands"
      ;; Valid 5-edge deep spine (n-anc up to 4) + illegal 6th edge (n-anc=5 -> dropped) + bad pstep/prank
      (let ((plan (compile-eagle-rollout-plan '((0 . 0) (1 . 0) (2 . 0) (3 . 0) (4 . 0) (5 . 0) (9 . 0) (0 . 5)))))
        (check (vector-length plan) => 5)
        ;; Step 0 (edges[0]) is used by step 1, leaf step 4 is not used
        (check (vector-ref (vector-ref plan 0) 8) => #t)
        (check (vector-ref (vector-ref plan 4) 8) => #f)
        (check (vector-ref (vector-ref plan 4) 4) => 4)
        (check (vector-ref (vector-ref plan 4) 7) => 6))
      ;; Entropy topology selector across all 4 bands + cap < 4 guard + root mass gate
      (check (.call EagleEntropyTopologyPolicy. .admit-root-mass? 0.24) => #t)
      (check (.call EagleEntropyTopologyPolicy. .admit-root-mass? 0.23) => #f)
      (check (.@ (.call EagleEntropyTopologyPolicy. .select-topology 4.0 8) topology-id) => 'narrow-probe)
      (check (.@ (.call EagleEntropyTopologyPolicy. .select-topology 0.5 3) topology-id) => 'narrow-probe)
      (check (.@ (.call EagleEntropyTopologyPolicy. .select-topology 0.8 8) topology-id) => 'deep-spine)
      (check (.@ (.call EagleEntropyTopologyPolicy. .select-topology 2.5 8) topology-id) => 'bushy-prose)
      (check (.@ (.call EagleEntropyTopologyPolicy. .select-topology 1.5 8) topology-id) => 'balanced-branch)
      (check (vector-length (.call EagleEntropyTopologyPolicy. .select-plan 0.8 8)) => 5))))
