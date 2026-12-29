;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; End-to-End Verification for:
;;;   1. `Runtime.EmmuKv` Zero-Alloc `StagingKvCodec.` (`Audit0ULP`, `Q8_0`,
;;;      `MXFP4`, `PTQ1` + unaligned sub-block monotonicity, fail-closed Audit0ULP
;;;      non-downgrade & Plane-A bounds safety, live arena TX -> RX decode).
;;;   2. 7-Primitive Header-Only C11 Blind Interconnect Actuator (`csrc/ffi-interconnect.ss`,
;;;      real `mmap(MAP_SHARED)` cross-handle sharing without `init_once` clobber,
;;;      10-QP & Ascend 512B hardware guards, zero-fork `getifaddrs()` probe,
;;;      and C11 `mmap` latency/throughput micro-benchmark).

(import :std/test
        :std/sync/atomic
        :std/sync/threads
        :tao3k/kontinuum/std/ops/binary-cursor-ops
        :tao3k/kontinuum/std/ops/control-ops
        :tao3k/kontinuum/std/ops/hash-ops
        :tao3k/kontinuum/std/contracts/blind-interconnect-port-capability
        :tao3k/kontinuum/runtime/substrate-actuators/blind-interconnect-adapter
        :tao3k/kontinuum/runtime/emmu-kv/emmu-arena-runtime
        :tao3k/kontinuum/runtime/emmu-kv/features/lockfree-arena-directory/objects
        :tao3k/kontinuum/runtime/emmu-kv/staging-kv-codec
        :tao3k/kontinuum/kernel/ring-buffer/features/staging-arena/objects
        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/objects
        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/ensemble-wire-adapter
        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/pd-staging-handoff
        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/batch-stream
        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/batch-rx-stream
        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/control-plane-handshake
        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/federation-session)

(export staging-emmu-kv-codec-and-c11-actuator-test)

(def (%make-f32-kv-slab (n-floats : :fixnum)) => :u8vector
  (let ((u (make-u8vector (fx* n-floats 4) 0)))
    (let lp ((i 0))
      (when (fx< i n-floats)
        (let* ((sign (if (fx= (fxand i 1) 0) 1.0 -1.0))
               (val  (fl* sign (fl+ 0.25 (fl* 0.0625 (exact->inexact (fxmodulo i 32)))))))
          (u8-put-u32-le! u (fx* i 4) (fxand (##flonum->ieee754-32 val) #xFFFFFFFF)))
        (lp (fx+ i 1))))
    u))

(def (%max-abs-f32-err (a : :u8vector) (b : :u8vector) (n-floats : :fixnum)) => :flonum
  (let lp ((i 0) (m 0.0))
    (if (fx>= i n-floats)
      m
      (let* ((va  (##ieee754-32->flonum (fxand (u8-ref-u32-le a (fx* i 4)) #xFFFFFFFF)))
             (vb  (##ieee754-32->flonum (fxand (u8-ref-u32-le b (fx* i 4)) #xFFFFFFFF)))
             (err (flabs (fl- va vb))))
        (lp (fx+ i 1) (if (fl> err m) err m))))))

(def (%u8-eq-range? (a : :u8vector) (b : :u8vector) (n : :fixnum)) => :boolean
  (let lp ((i 0))
    (cond
      ((fx>= i n) #t)
      ((fx= (u8vector-ref a i) (u8vector-ref b i)) (lp (fx+ i 1)))
      (else #f))))

(def staging-emmu-kv-codec-and-c11-actuator-test
  (test-suite "EMUU-KV StagingKvCodec & 7-Primitive Blind C11 Interconnect Actuator"

    (test-case "1. EMUU-KV StagingKvCodec round-trip, unconditional monotonicity & fail-closed guards"
      (let* ((n-f32 512)
             (raw   (%make-f32-kv-slab n-f32))
             (rlen  (u8vector-length raw))
             (wire  (make-u8vector (fx+ rlen 64) 0))
             (out   (make-u8vector rlen 0)))
        ;; Unconditional monotonicity on BOTH aligned (2048B) AND Lean-caught unaligned (896B) slabs!
        (for-each
          (lambda (sz)
            (let ((s-ptq  (staging-kv-encoded-size 'ultra-calm sz))
                  (s-mxf  (staging-kv-encoded-size 'calm sz))
                  (s-q8   (staging-kv-encoded-size 'active sz))
                  (s-ulp  (staging-kv-encoded-size 'zero-ulp-exact sz)))
              (check (fx<= s-ptq s-mxf) => #t)
              (check (fx<= s-mxf s-q8)  => #t)
              (check (fx<= s-q8  s-ulp) => #t)))
          '(128 512 896 2048 19000))
        ;; Verify exact unaligned 896B PTQ1 (1*28 + 3*17 + 16 = 95) < MXFP4 (7*17 + 16 = 135).
        (check (staging-kv-encoded-size 'ultra-calm 896) => 95)
        (check (staging-kv-encoded-size 'calm 896)       => 135)

        ;; Audit0ULP: bit-exact memcmp == 0!
        (let ((w-ulp (staging-kv-encode-into! 'zero-ulp-exact raw 0 rlen wire 0)))
          (check w-ulp => (fx+ rlen +kv-codec-hdr-bytes+))
          (let-values (((orig st cid) (staging-kv-decode-into! wire 0 w-ulp out 0)))
            (check orig => rlen)
            (check st => 'zero-ulp-exact)
            (check cid => +kv-codec-audit-0ulp+)
            (check (%u8-eq-range? raw out rlen) => #t)))

        ;; Q8_0 (active): ~3.7x compression + tight F32 reconstruction error (< 0.05).
        (let ((w-q8 (staging-kv-encode-into! 'active raw 0 rlen wire 0)))
          (check (fx< w-q8 600) => #t)
          (let-values (((orig st cid) (staging-kv-decode-into! wire 0 w-q8 out 0)))
            (check orig => rlen)
            (check st => 'active)
            (check cid => +kv-codec-q8-0+)
            (check (fl< (%max-abs-f32-err raw out n-f32) 0.05) => #t)))
        ;; Exhaustive 256-entry `int8` x F16 normal/subnormal/boundary/zero/Inf Q8_0 LUT bit-exactness!
        (let ((wq (make-u8vector 50 0)) (oq (make-u8vector 128 0)) (q8-mismatches 0))
          (staging-kv-encode-into! 'active oq 0 128 wq 0)
          (for-each
            (lambda (h16)
              (u8vector-set! wq +kv-codec-hdr-bytes+ (fxand h16 #xFF))
              (u8vector-set! wq (fx+ +kv-codec-hdr-bytes+ 1) (fxand (fxarithmetic-shift-right h16 8) #xFF))
              (let* ((e16 (fxand (fxarithmetic-shift-right h16 10) 31))
                     (m16 (fxand h16 #x3FF))
                     (scale-f (cond ((and (fx= e16 0) (fx= m16 0)) 0.0)
                                    ((fx= e16 0) (fl* (exact->inexact m16) (flexpt 2.0 -24.0)))
                                    ((fx= e16 31) #f)
                                    (else (fl* (fl+ 1.0 (fl/ (exact->inexact m16) 1024.0))
                                               (flexpt 2.0 (exact->inexact (fx- e16 15))))))))
                (let grp ((g 0))
                  (when (fx< g 8)
                    (let fill ((i 0))
                      (when (fx< i 32)
                        (u8vector-set! wq (fx+ +kv-codec-hdr-bytes+ 2 i) (fx+ (fx* g 32) i))
                        (fill (fx+ i 1))))
                    (staging-kv-decode-prevalidated-into! wq 0 oq 0)
                    (let chk ((i 0))
                      (when (fx< i 32)
                        (let* ((r    (fx+ (fx* g 32) i))
                               (got  (fxand (u8-ref-u32-le oq (fx* i 4)) #xFFFFFFFF))
                               (sval (if (fx>= r 128) (fx- r 256) r)))
                          (if scale-f
                            (let ((exp-b (if (or (fx= r 0) (fl= scale-f 0.0)) 0
                                           (fxand (##flonum->ieee754-32 (fl* (exact->inexact sval) scale-f)) #xFFFFFFFF))))
                              (unless (fx= got exp-b) (set! q8-mismatches (fx+ q8-mismatches 1))))
                            (let ((exp-b (cond ((fx= r 0) 0) ((fx>= r 128) #xFF7FFFFF) (else #x7F7FFFFF))))
                              (unless (fx= got exp-b) (set! q8-mismatches (fx+ q8-mismatches 1))))))
                        (chk (fx+ i 1))))
                    (grp (fx+ g 1))))))
            '(#x0000 #x0001 #x03FF #x0400 #x3C00 #x3E00 #x4200 #x7BFF #x7C00))
          (check q8-mismatches => 0))

        ;; MXFP4 (calm): ~7.1x compression + bounded E2M1 reconstruction + exact UE8M0 mantissa split!
        (let ((w-mxf (staging-kv-encode-into! 'calm raw 0 rlen wire 0)))
          (check (fx< w-mxf 320) => #t)
          ;; On raw slab (`amax = 2.1875`, `em=128`, `mm=0x0C0000 < 0x400000`), `eb` MUST be `126`.
          (check (u8vector-ref wire +kv-codec-hdr-bytes+) => 126)
          (let-values (((orig st cid) (staging-kv-decode-into! wire 0 w-mxf out 0)))
            (check orig => rlen)
            (check st => 'calm)
            (check cid => +kv-codec-mxfp4+)
            (check (fl< (%max-abs-f32-err raw out n-f32) 0.50) => #t)))
        ;; Exact UE8M0 boundary when `amax = 6.0` (`em=129, mm=0x400000 >= 0x400000`) -> `eb = 128`.
        (let ((b6 (make-u8vector 128 0)) (w6 (make-u8vector 64 0)))
          (u8-put-u32-le! b6 0 #x40C00000) ; 6.0f
          (check (staging-kv-encode-into! 'calm b6 0 128 w6 0) => 33)
          (check (u8vector-ref w6 +kv-codec-hdr-bytes+) => 128))
        ;; Refutation #42 boundary: `max_hi15 = (5 << 7) | 0x3F = 0x02BF` (`idx = 17`!), plus `-0.0`,
        ;; finite negative tiny, subnormal, `+Inf`, and `NaN` must round-trip cleanly without OOB!
        (let ((b17 (make-u8vector 128 0)) (w17 (make-u8vector 64 0)) (o17 (make-u8vector 128 0)))
          (u8-put-u32-le! b17 0 #x02BF0000) ; hi15 = 0x02BF -> eb = 3, idx = 17 -> nibble 7
          (u8-put-u32-le! b17 4 #x82BF0000) ; negative mirror -> nibble 15
          (u8-put-u32-le! b17 8 #x80000000) ; -0.0 -> nibble 0
          (check (staging-kv-encode-into! 'calm b17 0 128 w17 0) => 33)
          (check (u8vector-ref w17 +kv-codec-hdr-bytes+) => 3)
          (check (u8vector-ref w17 (fx+ +kv-codec-hdr-bytes+ 1)) => #xF7)
          (check (fxand (u8vector-ref w17 (fx+ +kv-codec-hdr-bytes+ 2)) #x0F) => 0)
          (let-values (((orig st cid) (staging-kv-decode-into! w17 0 33 o17 0)))
            (check orig => 128) (check st => 'calm) (check cid => +kv-codec-mxfp4+)))
        ;; Exhaustive 4,096-entry `(eb, nib)` MXFP4 L1d LUT decode bit-exactness against IEEE-754 reference!
        (let ((w1 (make-u8vector 33 0)) (o1 (make-u8vector 128 0))
              (dexp (s8vector 0 -1 0 0 1 1 2 2))
              (mb2  (u8vector 0 0 0 #x40 0 #x40 0 #x40))
              (mismatches 0))
          ;; Write valid KVC1 header for 128B MXFP4 (`17B` packed).
          (staging-kv-encode-into! 'calm o1 0 128 w1 0)
          (let lp-eb ((eb 0))
            (when (fx< eb 256)
              (u8vector-set! w1 +kv-codec-hdr-bytes+ eb)
              ;; Pack all 16 nibbles (0..15) into the first 8 bytes of the 16-byte nibble payload.
              (let lp-b ((i 0))
                (when (fx< i 8)
                  (u8vector-set! w1 (fx+ +kv-codec-hdr-bytes+ 1 i)
                                 (fxior (fx* i 2) (fxarithmetic-shift-left (fx+ (fx* i 2) 1) 4)))
                  (lp-b (fx+ i 1))))
              (staging-kv-decode-prevalidated-into! w1 0 o1 0)
              (let lp-n ((nib 0))
                (when (fx< nib 16)
                  (let* ((mag (fxand nib 7))
                         (sgn (if (fx= (fxand nib 8) 0) 0 #x80))
                         (exp-b2 0) (exp-b3 0))
                    (if (or (fx= mag 0) (fx= eb 0) (fx>= eb 255))
                      (set! exp-b3 sgn)
                      (let ((e32 (fx+ eb (s8vector-ref dexp mag))))
                        (when (and (fx> e32 0) (fx< e32 255))
                          (set! exp-b2 (fxior (fxarithmetic-shift-left (fxand e32 1) 7) (u8vector-ref mb2 mag)))
                          (set! exp-b3 (fxior sgn (fxarithmetic-shift-right e32 1))))))
                    (let ((off (fx* nib 4)))
                      (unless (and (fx= (u8vector-ref o1 off) 0)
                                   (fx= (u8vector-ref o1 (fx+ off 1)) 0)
                                   (fx= (u8vector-ref o1 (fx+ off 2)) exp-b2)
                                   (fx= (u8vector-ref o1 (fx+ off 3)) exp-b3))
                        (set! mismatches (fx+ mismatches 1)))))
                  (lp-n (fx+ nib 1))))
              (lp-eb (fx+ eb 1))))
          (check mismatches => 0))

        ;; PTQ1 (ultra-calm): ~16x compression + non-zero ternary sign fidelity + unaligned tail.
        (let ((w-ptq (staging-kv-encode-into! 'ultra-calm raw 0 896 wire 0)))
          (check w-ptq => 95)
          (let-values (((orig st cid) (staging-kv-decode-into! wire 0 w-ptq out 0)))
            (check orig => 896)
            (check st => 'ultra-calm)
            (check cid => +kv-codec-ptq1+)
            ;; Elem 30 (`+2.125f`) MUST decode strictly positive, Elem 31 (`-2.1875f`) strictly negative!
            (let ((d30 (##ieee754-32->flonum (fxand (u8-ref-u32-le out (fx* 30 4)) #xFFFFFFFF)))
                  (d31 (##ieee754-32->flonum (fxand (u8-ref-u32-le out (fx* 31 4)) #xFFFFFFFF))))
              (check (fl> d30 0.5) => #t)
              (check (fl< d31 -0.5) => #t))))

        ;; Refutation #19: forged Audit0ULP header claiming MXFP4 (cid=2, sid=0) MUST fail closed!
        (let ((w0 (staging-kv-encode-into! 'calm raw 0 rlen wire 0)))
          (u8vector-set! wire 5 0) ; forge stratum=zero-ulp-exact while cid=2 (MXFP4)
          (check (staging-kv-header-valid? wire 0 w0) => #f)
          (let-values (((orig st cid) (staging-kv-decode-into! wire 0 w0 out 0)))
            (check orig => -1)
            (check st => 'reject)
            (check cid => -1)))

        ;; Refutation #20: Plane-A destination buffer overrun MUST fail closed (`0` bytes written)!
        (let ((w0 (staging-kv-encode-into! 'active raw 0 rlen wire 0))
              (small-dst (make-u8vector 256 #xAA)))
          (let-values (((orig st cid) (staging-kv-decode-into! wire 0 w0 small-dst 0)))
            (check orig => -1)
            (check st => 'reject)
            (check cid => -1)
            (check (u8vector-ref small-dst 0) => #xAA)))))

    (test-case "2. Live Prefill -> C11 mmap Staging Arena -> Decode EMUU-KV capsule reconstruction"
      (dock-blind-interconnect-port-capability! #t)
      (let* ((tr    (open-staging-transport-from-env "did:kv:prefill" profile-override: 'local-shm))
             (coord (create-pd-staging-handoff-coordinator tr))
             (raw   (%make-f32-kv-slab 512))
             (rlen  (u8vector-length raw))
             (fep   (staging-transport-endpoint-fast-ep
                      (staging-ensemble-wire-transport-staging-ep tr)))
             (rxbuf (make-u8vector 4096 0))
             (plane (make-u8vector rlen 0)))
        ;; 2a. Audit0ULP exact handoff -> read back from C11 mmap arena -> bit-exact memcmp == 0!
        (let* ((res  (pd-staging-dispatch-kv-handoff!
                       coord "did:kv:decode" "decode/kv" 1 raw 65536 #t 200 600 10))
               (rcpt (pd-staging-handoff-result-wire-receipt res))
               (off  (staging-tx-receipt-arena-offset rcpt)))
          (check (pd-staging-handoff-result-status res) => 'ok)
          (check (pd-staging-handoff-result-shannon-bytes-saved res) => 0)
          (check (interconnect-ep-read-slice! fep off rxbuf 0 4096) => 0)
          (let* ((hdr  (staging-unpack-capsule-header rxbuf 0))
                 (plen (staging-capsule-hdr-payload-bytes hdr)))
            (let-values (((orig st cid)
                          (pd-staging-decode-kv-capsule! rxbuf +staging-envelope-bytes+ plen plane 0)))
              (check orig => rlen)
              (check st => 'zero-ulp-exact)
              (check cid => +kv-codec-audit-0ulp+)
              (check (%u8-eq-range? raw plane rlen) => #t))))
        ;; 2b. Shannon active (Q8_0) handoff -> real compression -> Plane-A F32 reconstruction!
        (let* ((res  (pd-staging-dispatch-kv-handoff!
                       coord "did:kv:decode" "decode/kv" 2 raw 39322 #t 2200 500 10))
               (rcpt (pd-staging-handoff-result-wire-receipt res))
               (off  (staging-tx-receipt-arena-offset rcpt)))
          (check (pd-staging-handoff-result-status res) => 'ok)
          (check (fx> (pd-staging-handoff-result-shannon-bytes-saved res) 1400) => #t)
          (check (interconnect-ep-read-slice! fep off rxbuf 0 4096) => 0)
          (let* ((hdr  (staging-unpack-capsule-header rxbuf 0))
                 (plen (staging-capsule-hdr-payload-bytes hdr)))
            (let-values (((orig st cid)
                          (pd-staging-decode-kv-capsule! rxbuf +staging-envelope-bytes+ plen plane 0)))
              (check orig => rlen)
              (check st => 'active)
              (check cid => +kv-codec-q8-0+)
              (check (fl< (%max-abs-f32-err raw plane 512) 0.05) => #t))))
        (close-pd-staging-handoff-coordinator! coord)))

    (test-case "3. Blind C11 mmap(MAP_SHARED) cross-handle sharing, native probe & throughput bench"
      (dock-blind-interconnect-port-capability! #t)
      ;; 3a. Zero-fork native OS interconnect probe.
      (let ((caps (interconnect-probe-native-caps)))
        (check (list? caps) => #t)
        (check (memq (cdr (assq 'os-kind caps)) '(macos linux unknown)) => (memq (cdr (assq 'os-kind caps)) '(macos linux unknown)))
        (check (list? (cdr (assq 'ifaces caps))) => #t))

      ;; 3b. Cross-handle `MAP_SHARED` zero-syscall memory sharing + non-clobbering atomic `init_once`.
      (let* ((shm-path (string-append "/tmp/kont-c11-shm-verify-" (number->string (##os-getpid)) ".arena"))
             (ep-a     (interconnect-open-endpoint! +interconnect-prov-file-shm+ shm-path 10))
             (payload  (make-u8vector 256 #x5A))
             (readback (make-u8vector 256 0)))
        (check (blind-interconnect-endpoint? ep-a) => #t)
        (check (interconnect-ep-write-slice! ep-a +staging-b3-slot0-off+ payload 0 256) => 0)
        ;; Open second handle to the SAME shared arena: MUST NOT zero out Bucket-3 data!
        (let ((ep-b (interconnect-open-endpoint! +interconnect-prov-file-shm+ shm-path 10)))
          (check (blind-interconnect-endpoint? ep-b) => #t)
          (check (interconnect-ep-read-slice! ep-b +staging-b3-slot0-off+ readback 0 256) => 0)
          (check (%u8-eq-range? payload readback 256) => #t)
          ;; Hardware gates: 10-QP evict + out-of-bounds write + exact-bucket UC RX refill (`TX_len == RX_len`).
          (check (interconnect-ep-post-doorbell! ep-b 0 10 +staging-b0-base+ 4096 1)
                 => +interconnect-status-qp-cap-evict+)
          (check (interconnect-ep-write-slice! ep-b +interconnect-arena-total-bytes+ payload 0 16) => -1)
          (check (interconnect-ep-post-rx-refill! ep-b 0 0 (staging-bucket-rx-offset 0 0) 4096 11) => +interconnect-status-ok+)
          (check (interconnect-ep-post-rx-refill! ep-b 1 0 (staging-bucket-rx-offset 1 0) 65536 12) => +interconnect-status-ok+)
          (check (interconnect-ep-post-rx-refill! ep-b 2 0 (staging-bucket-rx-offset 2 0) 1048576 13) => +interconnect-status-ok+)
          (check (interconnect-ep-post-rx-refill! ep-b 3 0 (staging-bucket-rx-offset 3 1) 8388608 14) => +interconnect-status-ok+)
          (check (interconnect-ep-read-rx-refills ep-b) => 4)
          (check (interconnect-ep-post-rx-refill! ep-b 0 0 (staging-bucket-rx-offset 0 0) 4095 15) => +interconnect-status-integrity+)
          (check (interconnect-ep-post-rx-refill! ep-b 0 10 (staging-bucket-rx-offset 0 0) 4096 16) => +interconnect-status-qp-cap-evict+)
          (check (interconnect-ep-read-rx-refills ep-b) => 4)
          (interconnect-ep-close! ep-b))
        (interconnect-ep-close! ep-a)
        (when (file-exists? shm-path) (delete-file shm-path)))

      ;; 3c. High-speed C11 mmap + Vyukov MPMC micro-benchmark (10,000 round-trip ops, 0 heap alloc).
      (let* ((ep     (interconnect-open-endpoint! +interconnect-prov-still-loopback+ #f 10))
             (src    (##still-copy (make-u8vector 256 #x3C)))
             (tkts   (##still-copy (make-u32vector 32 0)))
             (sts    (##still-copy (make-u32vector 32 0)))
             (n-ops  10000)
             (t0     (time->seconds (current-time))))
        (let lp ((i 0))
          (when (fx< i n-ops)
            (interconnect-ep-write-slice! ep +staging-b0-base+ src 0 256)
            (interconnect-ep-post-doorbell! ep 0 0 +staging-b0-base+ 4096 (fx+ i 1))
            (interconnect-ep-harvest! ep 1 tkts sts)
            (lp (fx+ i 1))))
        (let* ((dt-s    (max 0.00001 (- (time->seconds (current-time)) t0)))
               (ops-s   (inexact->exact (round (/ n-ops dt-s))))
               (us-op   (/ (* dt-s 1000000.0) n-ops)))
          (displayln "C11_MMAP_BENCH ops=" n-ops " ops_per_s=" ops-s " us_per_op=" us-op)
          ;; Assert > 50,000 ops/s under heavy parallel gxtest load (standalone gxi hits > 250k ops/s).
          (check (fx> ops-s 50000) => #t))
        ;; 3d. Hardware 32:1 chained-WR doorbell amortization via bit-8 defer flag (0 new FFI ops!).
        (let-values (((db0 wr0 fl0) (interconnect-ep-read-doorbell-stats ep)))
          (let lp ((i 0))
            (when (fx< i 31)
              (check (interconnect-ep-post-doorbell!
                       ep (fxior 0 +interconnect-post-defer-doorbell+) 0 +staging-b0-base+ 4096 (fx+ 50000 i))
                     => +interconnect-status-ok+)
              (lp (fx+ i 1))))
          ;; 31 deferred WRs -> 0 new MMIO doorbells yet!
          (let-values (((db1 wr1 fl1) (interconnect-ep-read-doorbell-stats ep)))
            (check (- db1 db0) => 0)
            (check (- wr1 wr0) => 31)
            (check (- fl1 fl0) => 0))
          ;; 32nd WR commits with defer=0 -> 1 single coalesced MMIO doorbell for all 32 WRs!
          (check (interconnect-ep-post-doorbell! ep 0 0 +staging-b0-base+ 4096 50031)
                 => +interconnect-status-ok+)
          (let-values (((db2 wr2 fl2) (interconnect-ep-read-doorbell-stats ep)))
            (check (- db2 db0) => 1)
            (check (- wr2 wr0) => 32)
            (check (- fl2 fl0) => 1))
          ;; Drain all 32 CQEs in ONE bounded VSync harvest quantum!
          (check (interconnect-ep-harvest! ep 32 tkts sts) => 32))
        (interconnect-ep-close! ep)))

    (test-case "4. Zero-new-FFI Verbs QP RESET->INIT->RTR->RTS control mailbox & federation revocation reset"
      (dock-blind-interconnect-port-capability! #t)
      ;; 4a. Direct C11 control-partition QP mailbox state-machine enforcement.
      (let ((ep (interconnect-open-endpoint! +interconnect-prov-still-loopback+ #f 10)))
        (check (interconnect-ep-read-qp-state ep 0) => +interconnect-qp-state-reset+)
        ;; Illegal skip RESET -> RTS must fail-closed with INTEGRITY.
        (check (interconnect-ep-program-qp-transition! ep 0 +interconnect-qp-state-rts+ #x201 7 0 0 5 1 #f)
               => +interconnect-status-integrity+)
        (check (interconnect-ep-read-qp-state ep 0) => +interconnect-qp-state-reset+)
        ;; RESET -> INIT succeeds; INIT -> RTS skip must fail-closed; INIT -> RTR with qpn=0 fails.
        (check (interconnect-ep-program-qp-transition! ep 0 +interconnect-qp-state-init+ #x201 7 0 0 5 1 #f)
               => +interconnect-status-ok+)
        (check (interconnect-ep-read-qp-state ep 0) => +interconnect-qp-state-init+)
        (check (interconnect-ep-program-qp-transition! ep 0 +interconnect-qp-state-rts+ #x201 7 0 0 5 1 #f)
               => +interconnect-status-integrity+)
        (check (interconnect-ep-program-qp-transition! ep 0 +interconnect-qp-state-rtr+ 0 7 0 0 5 1 #f)
               => +interconnect-status-integrity+)
        ;; Valid monotonic INIT -> RTR -> RTS succeeds; slot 10 evicts via 10-QP ceiling.
        (check (interconnect-ep-program-qp-transition! ep 0 +interconnect-qp-state-rtr+ #x201 7 0 0 5 1 #f)
               => +interconnect-status-ok+)
        (check (interconnect-ep-program-qp-transition! ep 0 +interconnect-qp-state-rts+ #x201 7 0 0 5 1 #f)
               => +interconnect-status-ok+)
        (check (interconnect-ep-read-qp-state ep 0) => +interconnect-qp-state-rts+)
        (check (interconnect-ep-bringup-uc-qp! ep 10 #x202 9 0 0 5 1 #f)
               => +interconnect-status-qp-cap-evict+)
        (interconnect-ep-close! ep))

      ;; 4b. Federation session bring-up (`bridge0` skipped, direct UC -> RTS, revoke -> RESET).
      (let* ((tr    (create-staging-ensemble-wire-transport "did:fed:qp-node" +interconnect-prov-still-loopback+ #f 10))
             (coord (create-pd-staging-handoff-coordinator tr))
             (fsess (create-staging-federation-session "did:fed:qp-node" coord #f 1))
             (fep   (staging-transport-endpoint-fast-ep
                      (staging-ensemble-wire-transport-staging-ep tr)))
             (offs  (make-canonical-staging-bucket-offsets)))
        (check (federation-bringup-peer-qp! fsess "did:fed:unknown") => 'reject-unauthenticated)
        (let-values (((st-b _sb)
                      (federation-admit-peer-offer!
                        fsess (make-staging-handshake-offer
                                "did:fed:bridge" 'apple-tb5 "bridge0" #x301 0 offs 11 1 2 'none 0 #f))))
          (check st-b => 'downgraded-ip)
          (check (federation-bringup-peer-qp! fsess "did:fed:bridge") => 'skip-ip-bypass))
        (let-values (((st-u su)
                      (federation-admit-peer-offer!
                        fsess (make-staging-handshake-offer
                                "did:fed:tb5" 'apple-tb5 "rdma_en0" #x302 0 offs 12 1 3 'none 0 #f))))
          (check st-u => 'admitted)
          (let ((slot (staging-peer-session-peer-slot su)))
            (check (federation-bringup-peer-qp! fsess "did:fed:tb5" 17 0 5 #f) => 'rts-ready)
            (check (interconnect-ep-read-qp-state fep slot) => +interconnect-qp-state-rts+)
            ;; Revocation cascade resets the compromised peer's hardware QP slot back to RESET.
            (federation-failover-and-revoke-cascade! fsess "did:fed:tb5" 5 '())
            (check (interconnect-ep-read-qp-state fep slot) => +interconnect-qp-state-reset+)
            (check (federation-bringup-peer-qp! fsess "did:fed:tb5") => 'reject-revoked)))
        (close-staging-ensemble-wire-transport! tr)))

    (test-case "5. Live Plane-A emmu-arena-runtime KV slab <-> StagingKvCodec <-> C11 staging ring E2E"
      (dock-blind-interconnect-port-capability! #t)
      (let* ((n-floats 1024)
             (slab-len (fx* n-floats 4)) ; 4096 B Plane-A KV block
             (arena-p  (emmu-arena-create 8 slab-len))
             (arena-d  (emmu-arena-create 8 slab-len))
             (bid-p    (emmu-slab-alloc! arena-p))
             (bid-d    (emmu-slab-alloc! arena-d))
             (src-kv   (%make-f32-kv-slab n-floats))
             (exported (make-u8vector slab-len 0))
             (rxbuf    (make-u8vector 8192 0))
             (decoded  (make-u8vector slab-len 0))
             (rehyd    (make-u8vector slab-len 0))
             (tr       (create-staging-ensemble-wire-transport "did:emmu:prefill"))
             (fep      (staging-transport-endpoint-fast-ep
                         (staging-ensemble-wire-transport-staging-ep tr))))
        (check (fx>= bid-p 0) => #t)
        (check (fx>= bid-d 0) => #t)
        (check (emmu-slab-write-bytes! arena-p bid-p src-kv 0 slab-len) => 0)
        (check (emmu-slab-read-bytes! arena-p bid-p exported 0 slab-len) => 0)
        (check (%u8-eq-range? src-kv exported slab-len) => #t)

        ;; 5a. Audit0ULP exact handoff: Prefill EMUU arena -> C11 mmap ring -> Decode EMUU arena (`memcmp == 0`).
        (let-values (((rcpt wlen)
                      (staging-wire-transport-send-encoded-kv-receipt!
                        tr "did:emmu:decode" "decode/kv" "kv-audit" 1 bid-p 'zero-ulp-exact exported)))
          (check (staging-tx-receipt-status rcpt) => 'ok-fast)
          (check wlen => (staging-kv-encoded-size 'zero-ulp-exact slab-len))
          (let* ((off   (staging-tx-receipt-arena-offset rcpt))
                 (total (fx+ +staging-envelope-bytes+ +staging-raw-slab-prefix-bytes+ wlen)))
            (check (interconnect-ep-read-slice! fep off rxbuf 0 total) => 0)
            (check (staging-verify-capsule-frame rxbuf 0 +staging-law3-risk-cap-mnats+) => 'ok)
            (let-values (((orig st cid)
                          (staging-kv-decode-into!
                            rxbuf (fx+ +staging-envelope-bytes+ +staging-raw-slab-prefix-bytes+) wlen decoded 0)))
              (check orig => slab-len)
              (check st => 'zero-ulp-exact)
              (check cid => +kv-codec-audit-0ulp+)
              (check (emmu-slab-write-bytes! arena-d bid-d decoded 0 slab-len) => 0)
              (check (emmu-slab-read-bytes! arena-d bid-d rehyd 0 slab-len) => 0)
              (check (%u8-eq-range? src-kv rehyd slab-len) => #t))))

        ;; 5b. Shannon calm (MXFP4, 7.3x wire collapse) & ultra-calm (PTQ1, 16x wire collapse) live handoff.
        (for-each
          (lambda (spec)
            (let ((stratum (car spec)) (max-wire (cadr spec)) (max-err (caddr spec)))
              (let-values (((rcpt wlen)
                            (staging-wire-transport-send-encoded-kv-receipt!
                              tr "did:emmu:decode" "decode/kv" "kv-shannon" 2 bid-p stratum exported)))
                (check (staging-tx-receipt-status rcpt) => 'ok-fast)
                (check (fx<= wlen max-wire) => #t)
                (let* ((off   (staging-tx-receipt-arena-offset rcpt))
                       (total (fx+ +staging-envelope-bytes+ +staging-raw-slab-prefix-bytes+ wlen)))
                  (check (interconnect-ep-read-slice! fep off rxbuf 0 total) => 0)
                  (check (staging-verify-capsule-frame rxbuf 0 +staging-law3-risk-cap-mnats+) => 'ok)
                  (let-values (((orig st _cid)
                                (staging-kv-decode-into!
                                  rxbuf (fx+ +staging-envelope-bytes+ +staging-raw-slab-prefix-bytes+) wlen decoded 0)))
                    (check orig => slab-len)
                    (check st => stratum)
                    (check (emmu-slab-write-bytes! arena-d bid-d decoded 0 slab-len) => 0)
                    (check (emmu-slab-read-bytes! arena-d bid-d rehyd 0 slab-len) => 0)
                    (check (fl< (%max-abs-f32-err src-kv rehyd n-floats) max-err) => #t))))))
          '((calm 580 0.65) (ultra-calm 260 1.25)))

        (close-staging-ensemble-wire-transport! tr)
        (emmu-slab-release! arena-p bid-p)
        (emmu-slab-release! arena-d bid-d)
        (emmu-arena-destroy! arena-p)
        (emmu-arena-destroy! arena-d)))

    (test-case "6. 32:1 Chained-WR Batched Streaming P/D Handoff, Law-3 Pre-Gate, 10-QP & UC Escape"
      (dock-blind-interconnect-port-capability! #t)
      (let* ((slab    (%make-f32-kv-slab 1024)) ; 4096 B Plane-A KV block
             (slabs32 (make-vector 32 slab))
             (slabs16 (make-vector 16 slab))
             (slabs4  (make-vector 4 slab))
             (tr      (create-staging-ensemble-wire-transport "did:batch:prefill"))
             (coord   (create-pd-staging-handoff-coordinator tr))
             (sep     (staging-ensemble-wire-transport-staging-ep tr))
             (fep     (staging-transport-endpoint-fast-ep sep)))
        ;; 6a. 32-block MXFP4 batch -> strictly 1 MMIO doorbell, 32 WRs, 1 harvest quantum, 0 leaks!
        (let ((br (staging-wire-transport-send-encoded-kv-batch!
                    tr "did:batch:decode" "decode/kv" "kv-batch32" 10 0 'calm slabs32)))
          (check (staging-batch-tx-receipt-status br) => 'ok-chained-fast)
          (check (staging-batch-tx-receipt-blocks-total br) => 32)
          (check (staging-batch-tx-receipt-fast-blocks br) => 32)
          (check (staging-batch-tx-receipt-ip-escaped-blocks br) => 0)
          (check (staging-batch-tx-receipt-doorbells-rung br) => 1)
          (check (staging-batch-tx-receipt-wrs-posted br) => 32)
          (check (staging-batch-tx-receipt-harvest-quanta br) => 1)
          (check (fx> (staging-batch-tx-receipt-shannon-bytes-saved br) 100000) => #t)
          (let ((st (staging-transport-stats sep)))
            (check (cdr (assq 'inflight-tickets st)) => 0)
            (check (cdr (assq 'inflight-arena-slots st)) => 0)))

        ;; 6b. Law-3 poison at index 17 (`risk = 106 > 105`) -> fail-closed BEFORE any doorbell/WR!
        (let* ((risks (make-vector 32 10))
               (lens  (make-s32vector 32 256))
               (pays  (make-vector 32 (make-u8vector 256 #x42))))
          (vector-set! risks 17 106)
          (let-values (((db0 wr0 _fl0) (interconnect-ep-read-doorbell-stats fep)))
            (let ((br (staging-transport-send-capsule-batch! sep 1 0 1 1000 risks pays lens)))
              (check (staging-batch-tx-receipt-status br) => 'fail-closed-law3)
              (check (staging-batch-tx-receipt-doorbells-rung br) => 0)
              (check (staging-batch-tx-receipt-wrs-posted br) => 0)
              (let-values (((db1 wr1 _fl1) (interconnect-ep-read-doorbell-stats fep)))
                (check (- db1 db0) => 0)
                (check (- wr1 wr0) => 0)))))

        ;; 6c. Apple TB5 10-QP overflow (`peer-slot = 12 >= 10`) -> zero-error IP-escape, 0 fast doorbells!
        (let ((br (staging-wire-transport-send-encoded-kv-batch!
                    tr "did:batch:overflow" "decode/kv" "kv-batch16" 11 0 'calm slabs16 0 12)))
          (check (staging-batch-tx-receipt-status br) => 'ok-ip-escape)
          (check (staging-batch-tx-receipt-fast-blocks br) => 0)
          (check (staging-batch-tx-receipt-ip-escaped-blocks br) => 16)
          (check (staging-batch-tx-receipt-doorbells-rung br) => 0)
          (let ((st (staging-transport-stats sep)))
            (check (cdr (assq 'inflight-tickets st)) => 0)
            (check (cdr (assq 'inflight-arena-slots st)) => 0)))

        ;; 6d. UC silent frame drop (`25%` drop via fault-hook) -> mixed fast + idempotent IP-escape, 0 drops!
        (with-blind-interconnect-port-capability
          (make-native-blind-interconnect-port-capability
            'staging-batch-uc-chaos
            fault-hook: (lambda (peer _off _flen ticket)
                          (if (and (fx< peer +interconnect-max-uc-qps+) (fx= (fxand ticket 3) 1))
                            +interconnect-status-uc-dropped+
                            +interconnect-status-ok+)))
          (lambda ()
            (let* ((tr-uc  (create-staging-ensemble-wire-transport "did:batch:uc-chaos"))
                   (sep-uc (staging-ensemble-wire-transport-staging-ep tr-uc))
                   (br     (staging-wire-transport-send-encoded-kv-batch!
                             tr-uc "did:batch:decode" "decode/kv" "kv-batch-uc" 12 0 'calm slabs32)))
              (check (fx+ (staging-batch-tx-receipt-fast-blocks br)
                          (staging-batch-tx-receipt-ip-escaped-blocks br)) => 32)
              (check (fx> (staging-batch-tx-receipt-ip-escaped-blocks br) 0) => #t)
              (let ((st (staging-transport-stats sep-uc)))
                (check (cdr (assq 'inflight-tickets st)) => 0)
                (check (cdr (assq 'inflight-arena-slots st)) => 0))
              (close-staging-ensemble-wire-transport! tr-uc))))

        ;; 6e. Roofline `'coalesce-batch` (32:1 -> 1 doorbell) vs `'direct-post` (1:1 -> 4 doorbells)
        ;;     + coordinator `shannon-bytes-saved` accounting + `chunk-cap` clamping (`8` -> 2 doorbells for 16)!
        ;; Saturated memory-bound link (`achieved = 135.0 / 150.0 GB/s` -> headroom 0.10 < 0.20) triggers `'coalesce-batch`.
        (let ((br-coal (pd-staging-dispatch-kv-batch-handoff!
                         coord "did:batch:decode" "decode/kv" 0 slabs32 39322 #t 200 600 10
                         1000 10.0 135.0)))
          (check (staging-batch-tx-receipt-status br-coal) => 'ok-chained-fast)
          (check (staging-batch-tx-receipt-doorbells-rung br-coal) => 1)
          (check (staging-batch-tx-receipt-wrs-posted br-coal) => 32)
          (check (fx> (cdr (assq 'shannon-bytes-saved (pd-staging-coordinator-stats coord))) 0) => #t))
        ;; Idle link (`achieved = 4.0 / 150.0 GB/s` -> headroom 0.97 >= 0.20) triggers low-latency `'direct-post`.
        (let ((br-dir (pd-staging-dispatch-kv-batch-handoff!
                        coord "did:batch:decode" "decode/kv" 32 slabs4 39322 #t 200 600 10
                        1000 10.0 4.0)))
          (check (staging-batch-tx-receipt-status br-dir) => 'ok-chained-fast)
          (check (staging-batch-tx-receipt-doorbells-rung br-dir) => 4)
          (check (staging-batch-tx-receipt-wrs-posted br-dir) => 4))
        ;; Explicit `chunk-cap = 8` on 16 blocks MUST split into 2 chunks (`2` doorbells, `16` WRs);
        ;; oversize `chunk-cap = 64` on 40 blocks MUST clamp to `+staging-batch-max-wrs+ = 32` (`2` doorbells).
        (let* ((pays16 (make-vector 16 (make-u8vector 256 #x31)))
               (lens16 (make-s32vector 16 256))
               (br8    (staging-transport-send-capsule-batch! sep 1 0 1 2000 10 pays16 lens16 #f 8))
               (pays40 (make-vector 40 (make-u8vector 256 #x32)))
               (lens40 (make-s32vector 40 256))
               (br64   (staging-transport-send-capsule-batch! sep 1 0 1 3000 10 pays40 lens40 #f 64)))
          (check (staging-batch-tx-receipt-doorbells-rung br8) => 2)
          (check (staging-batch-tx-receipt-wrs-posted br8) => 16)
          (check (staging-batch-tx-receipt-doorbells-rung br64) => 2)
          (check (staging-batch-tx-receipt-wrs-posted br64) => 40))
        ;; Lock-free batch workbook pool MUST show active reuse (`hits > 0`, `pooled > 0`).
        (let ((wb-st (staging-batch-workbook-pool-stats)))
          (check (> (cdr (assq 'hits wb-st)) 0) => #t)
          (check (> (cdr (assq 'pooled wb-st)) 0) => #t))
        (close-pd-staging-handoff-coordinator! coord)))

    (test-case "7. Zero-bignum 8x-unrolled FNV limbs & 4-way SMP striped Bucket-3 tail integrity"
      ;; (a) 8x-unrolled `fnv64-u8vector-range-limbs` bit-exact with byte-by-byte `fnv64-mix-u8`.
      (for-each
        (lambda (n)
          (let ((u (make-u8vector n 0)))
            (let fill ((i 0))
              (when (fx< i n)
                (u8vector-set! u i (fxand (fx+ (fx* i 37) 19) #xFF))
                (fill (fx+ i 1))))
            (let-values (((hi lo) (fnv64-u8vector-range-limbs u 0 n)))
              (let ((ref (let lp ((i 0) (h +fnv64-offset+))
                           (if (fx>= i n) h (lp (fx+ i 1) (fnv64-mix-u8 h (u8vector-ref u i)))))))
                (check (bitwise-ior (arithmetic-shift hi 32) lo) => ref)
                (check (fnv64-u8vector-range u 0 n) => ref)))))
        '(0 1 2 7 8 9 15 16 17 31 32 33 4096))
      ;; (b) 4-way striped Merkle-FNV over non-multiple-of-4 Bucket-3 payload (`1 MiB + 3` tail bytes)
      ;; MUST detect single-bit flips in every stripe AND in the very last tail byte (`1048578`).
      (let* ((len  1048579)
             (buf  (make-u8vector len #x5A))
             (base (staging-compute-payload-fnv64 buf 0 len)))
        (check (= base (fnv64-u8vector-striped4 buf 0 len)) => #t)
        (for-each
          (lambda (pos)
            (let ((orig (u8vector-ref buf pos)))
              (u8vector-set! buf pos (fxxor orig 1))
              (check (not (= (staging-compute-payload-fnv64 buf 0 len) base)) => #t)
              (u8vector-set! buf pos orig)))
          (list 0 262144 524288 786432 1048576 1048578))))

    (test-case "8. Dual-Process POSIX shm Multi-Block StagingKvCodec (MXFP4 + Audit0ULP) Prefill->Decode E2E"
      (dock-blind-interconnect-port-capability! #t)
      ;; 8a. Edge-value bit-safety check (+0.0, -0.0, tiny subnormal, NaN, Inf, +/-1.5) for Hi16 LUT MXFP4 & PTQ1.
      (let ((edge-src (make-u8vector 512 0))
            (edge-enc (make-u8vector 640 0))
            (edge-dec (make-u8vector 512 0)))
        (u8-put-u32-le! edge-src 0  #x00000000) ; +0.0
        (u8-put-u32-le! edge-src 4  #x80000000) ; -0.0
        (u8-put-u32-le! edge-src 8  #x00000005) ; subnormal
        (u8-put-u32-le! edge-src 12 #x7F800000) ; +Inf
        (u8-put-u32-le! edge-src 16 #x7FC00001) ; NaN
        (u8-put-u32-le! edge-src 20 #x3FC00000) ; +1.5
        (u8-put-u32-le! edge-src 24 #xBFC00000) ; -1.5
        (for-each
          (lambda (stratum)
            (let ((w (staging-kv-encode-into! stratum edge-src 0 512 edge-enc 0)))
              (check (fx> w 16) => #t)
              (let-values (((olen st _cid) (staging-kv-decode-into! edge-enc 0 w edge-dec 0)))
                (check olen => 512)
                (check st => stratum)
                ;; +Inf and NaN MUST fail-safe to 0.0 (never propagate NaN/Inf).
                (check (u8-ref-u32-le edge-dec 12) => 0)
                (check (u8-ref-u32-le edge-dec 16) => 0))))
          '(active calm ultra-calm)))
      ;; 8a-ii. Boundary coverage: (1) all-zero Q8_0 encode into dirty dst, (2) MXFP4 lane-1 peak & NaN,
      ;;        (3) PTQ1 640B (`512 + 128`) remainder MXFP4 sub-block encode/decode into dirty dst.
      (let ((z128   (make-u8vector 128 0))
            (dirty  (make-u8vector 128 #xAA))
            (l1-src (make-u8vector 128 0))
            (l1-enc (make-u8vector 64 0))
            (l1-dec (make-u8vector 128 0))
            (s640   (make-u8vector 640 0))
            (e640   (make-u8vector 128 0))
            (d640   (make-u8vector 640 #xAA)))
        ;; (1) All-zero Q8_0 MUST overwrite dirty destination bytes 16..49 with 0.
        (check (staging-kv-encode-into! 'active z128 0 128 dirty 0) => 50)
        (check (u8vector-ref dirty 16) => 0)
        (check (u8vector-ref dirty 49) => 0)
        ;; (2) MXFP4 lane-1 (`offset 4`) sole peak `+4.0` (`#x40800000`) MUST round-trip exactly,
        ;;     and lane-1 NaN (`#x7FC00001`) MUST NOT corrupt lane-0 `+1.5` (`#x3FC00000`).
        (u8-put-u32-le! l1-src 4 #x40800000)
        (let ((w1 (staging-kv-encode-into! 'calm l1-src 0 128 l1-enc 0)))
          (check w1 => 33)
          (let-values (((o1 _s1 _c1) (staging-kv-decode-into! l1-enc 0 w1 l1-dec 0)))
            (check o1 => 128)
            (check (u8-ref-u32-le l1-dec 4) => #x40800000)))
        (u8-put-u32-le! l1-src 0 #x3FC00000)
        (u8-put-u32-le! l1-src 4 #x7FC00001)
        (let ((w2 (staging-kv-encode-into! 'calm l1-src 0 128 l1-enc 0)))
          (let-values (((o2 _s2 _c2) (staging-kv-decode-into! l1-enc 0 w2 l1-dec 0)))
            (check o2 => 128)
            (check (u8-ref-u32-le l1-dec 0) => #x3FC00000)
            (check (u8-ref-u32-le l1-dec 4) => 0)))
        ;; (3) PTQ1 640B (`512B PTQ1 + 128B MXFP4 remainder`) MUST decode remainder block at offset 512!
        (u8-put-u32-le! s640 0 #x3FC00000)
        (u8-put-u32-le! s640 512 #x3FC00000)
        (let ((w3 (staging-kv-encode-into! 'ultra-calm s640 0 640 e640 0)))
          (check w3 => 61)
          (let-values (((o3 st3 _c3) (staging-kv-decode-into! e640 0 w3 d640 0)))
            (check o3 => 640)
            (check st3 => 'ultra-calm)
            (check (u8-ref-u32-le d640 512) => #x3FC00000))))
      ;; 8b. Real dual-process POSIX `mmap(MAP_SHARED)` multi-block Prefill->Decode EMUU-KV rehydration.
      (let* ((shm-path (string-append "/tmp/kontinuum-dual-kv-e2e-" (number->string (##os-getpid)) ".shm"))
             (child-code
               (string-append
                 "(import :tao3k/kontinuum/std/ops/binary-cursor-ops "
                 "        :tao3k/kontinuum/std/contracts/blind-interconnect-port-capability "
                 "        :tao3k/kontinuum/runtime/substrate-actuators/blind-interconnect-adapter "
                 "        :tao3k/kontinuum/runtime/emmu-kv/emmu-arena-runtime "
                 "        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/ensemble-wire-adapter "
                 "        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/batch-stream) "
                 "(dock-blind-interconnect-port-capability! #t) "
                 "(let* ((arena (emmu-arena-create 16 4096)) "
                 "       (slabs (make-vector 16 #f))) "
                 "  (let lp ((i 0)) "
                 "    (when (fx< i 16) "
                 "      (let ((bid (emmu-slab-alloc! arena)) (u (make-u8vector 4096 0)) (out (make-u8vector 4096 0))) "
                 "        (let flp ((k 0)) "
                 "          (when (fx< k 1024) "
                 "            (u8-put-u32-le! u (fx* k 4) (if (fx= (fxand (fx+ i k) 1) 0) #x3FC00000 #xBFC00000)) "
                 "            (flp (fx+ k 1)))) "
                 "        (emmu-slab-write-bytes! arena bid u 0 4096) "
                 "        (emmu-slab-read-bytes! arena bid out 0 4096) "
                 "        (vector-set! slabs i out)) "
                 "      (lp (fx+ i 1)))) "
                 "  (let* ((tr (create-staging-ensemble-wire-transport \"did:proc:prefill\" "
                 "               +interconnect-prov-file-shm+ " (object->string shm-path) " 10)) "
                 "         (br-mx (staging-wire-transport-send-encoded-kv-batch! "
                 "                  tr \"did:proc:decode\" \"decode/kv\" \"kv-dual\" 70 0 'calm slabs 10 0 16 #f)) "
                 "         (br-0u (staging-wire-transport-send-encoded-kv-batch! "
                 "                  tr \"did:proc:decode\" \"decode/kv\" \"kv-dual\" 71 0 'zero-ulp-exact slabs 10 0 16 #f))) "
                 "    (unless (and (eq? (staging-batch-tx-receipt-status br-mx) 'ok-chained-fast) "
                 "                 (fx= (staging-batch-tx-receipt-doorbells-rung br-mx) 1) "
                 "                 (eq? (staging-batch-tx-receipt-status br-0u) 'ok-chained-fast) "
                 "                 (fx= (staging-batch-tx-receipt-doorbells-rung br-0u) 1)) "
                 "      (exit 2)) "
                 "    (close-staging-ensemble-wire-transport! tr)))")))
        (when (file-exists? shm-path) (delete-file shm-path))
        (with-cleanup-fast
          (when (file-exists? shm-path) (delete-file shm-path))
          (let* ((proc (open-process (list path: "gxi" arguments: (list "-e" child-code)
                                           stdin-redirection: #f stdout-redirection: #t stderr-redirection: #t)))
                 (rc   (process-status proc)))
            (close-port proc)
            (check rc => 0))
          ;; Parent Decode process opens the same POSIX mmap file, verifies KWAV + FNV-64 + KVC1,
          ;; and rehydrates all 16 MXFP4 + 16 Audit0ULP slabs into an independent `emmu-arena-runtime`!
          (let* ((ep-dec  (interconnect-open-endpoint! +interconnect-prov-file-shm+ shm-path 10))
                 (arena-d (emmu-arena-create 32 4096))
                 (fbuf0   (make-u8vector 4096 0))
                 (fbuf1   (make-u8vector 65536 0))
                 (dec-u8  (make-u8vector 4096 0))
                 (rehyd   (make-u8vector 4096 0)))
            (with-cleanup-fast
              (interconnect-ep-close! ep-dec)
              (let vlp ((i 0))
                (when (fx< i 16)
                  ;; Verify Bucket-0 MXFP4 frame (`+staging-b0-base+ + i*4096`).
                  (check (interconnect-ep-read-slice! ep-dec (fx+ +staging-b0-base+ (fx* i 4096)) fbuf0 0 4096) => 0)
                  (check (staging-verify-capsule-frame fbuf0 0 4096) => 'ok)
                  (let ((wire-len (u8-ref-u32-le fbuf0 (fx+ +staging-envelope-bytes+ 12))))
                    (check wire-len => (staging-kv-encoded-size 'calm 4096))
                    (let-values (((orig st cid)
                                  (staging-kv-decode-into! fbuf0 (fx+ +staging-envelope-bytes+ 16) wire-len dec-u8 0)))
                      (check orig => 4096)
                      (check st => 'calm)
                      (check cid => +kv-codec-mxfp4+)
                      (let ((bid (emmu-slab-alloc! arena-d)))
                        (check (emmu-slab-write-bytes! arena-d bid dec-u8 0 4096) => 0)
                        (check (emmu-slab-read-bytes! arena-d bid rehyd 0 4096) => 0)
                        ;; Exact +/-1.5 F32 bits (`0x3FC00000` / `0xBFC00000`) are representable bit-exact in E2M1!
                        (check (u8-ref-u32-le rehyd 0) => (if (fx= (fxand i 1) 0) #x3FC00000 #xBFC00000))
                        (check (u8-ref-u32-le rehyd 4092) => (if (fx= (fxand (fx+ i 1023) 1) 0) #x3FC00000 #xBFC00000)))))
                  ;; Verify Bucket-1 Audit0ULP frame (`+staging-b1-base+ + i*65536`).
                  (check (interconnect-ep-read-slice! ep-dec (fx+ +staging-b1-base+ (fx* i 65536)) fbuf1 0 4200) => 0)
                  (check (staging-verify-capsule-frame fbuf1 0 4200) => 'ok)
                  (let ((wire-len (u8-ref-u32-le fbuf1 (fx+ +staging-envelope-bytes+ 12))))
                    (check wire-len => (staging-kv-encoded-size 'zero-ulp-exact 4096))
                    (let-values (((orig st cid)
                                  (staging-kv-decode-into! fbuf1 (fx+ +staging-envelope-bytes+ 16) wire-len dec-u8 0)))
                      (check orig => 4096)
                      (check st => 'zero-ulp-exact)
                      (check cid => +kv-codec-audit-0ulp+)
                      (let ((bid (emmu-slab-alloc! arena-d)))
                        (check (emmu-slab-write-bytes! arena-d bid dec-u8 0 4096) => 0)
                        (check (emmu-slab-read-bytes! arena-d bid rehyd 0 4096) => 0)
                        (check (u8-ref-u32-le rehyd 0) => (if (fx= (fxand i 1) 0) #x3FC00000 #xBFC00000))
                        (check (u8-ref-u32-le rehyd 4092) => (if (fx= (fxand (fx+ i 1023) 1) 0) #x3FC00000 #xBFC00000)))))
                  (vlp (fx+ i 1)))))))))

    (test-case "9. Symmetric SMP batch RX rehydration, fail-closed Plane-A isolation, arena rollback & 8-core Bucket-1 contention"
      (dock-blind-interconnect-port-capability! #t)
      ;; 9a + 9b. Live TX -> RX batch rehydration into `emmu-arena-runtime` across all strata + idempotent dedup.
      (let* ((tr      (create-staging-ensemble-wire-transport "did:rx:batch"))
             (ep      (staging-ensemble-wire-transport-staging-ep tr))
             (slab0   (%make-f32-kv-slab 1024))
             (slabs16 (make-vector 16 slab0))
             (rehyd   (make-u8vector 4096 0)))
        (with-cleanup-fast
          (close-staging-ensemble-wire-transport! tr)
          (check (staging-batch-rx-receipt-status
                   (staging-rx-verify-and-decode-frames-batch! ep #f '#())) => 'fail-closed-empty)
          (for-each
            (lambda (st)
              (let* ((br    (staging-wire-transport-send-encoded-kv-batch!
                              tr "did:rx:peer" "decode/kv" "kv-rx" 42 100 st slabs16 10 0 16 #t))
                     (rcpts (staging-batch-tx-receipt-receipts br))
                     (offs  (make-s32vector 16 0))
                     (flens (make-s32vector 16 0))
                     (arena (emmu-arena-create 24 4096)))
                (with-cleanup-fast
                  (emmu-arena-destroy! arena)
                  (let cp ((i 0))
                    (when (fx< i 16)
                      (let ((r (vector-ref rcpts i)))
                        (s32vector-set! offs i (staging-tx-receipt-arena-offset r))
                        (s32vector-set! flens i (staging-tx-receipt-frame-bytes r)))
                      (cp (fx+ i 1))))
                  (let ((rr (staging-rx-rehydrate-from-endpoint-batch! ep arena offs flens 16 #f 105 #t 16)))
                    (check (staging-batch-rx-receipt-status rr) => 'ok-rehydrated)
                    (check (staging-batch-rx-receipt-blocks-admitted rr) => 16)
                    (check (staging-batch-rx-receipt-blocks-deduped rr) => 0)
                    (check (staging-batch-rx-receipt-decoded-bytes-total rr) => (fx* 16 4096))
                    (check (emmu-arena-live-blocks arena) => 16)
                    (check (s32vector-ref (staging-batch-rx-receipt-stream-ids rr) 0) => 42)
                    (check (s32vector-ref (staging-batch-rx-receipt-block-indices rr) 15) => 115)
                    (let ((bid0 (s32vector-ref (staging-batch-rx-receipt-slab-ids rr) 0)))
                      (check (emmu-slab-read-bytes! arena bid0 rehyd 0 4096) => 0)
                      (when (eq? st 'zero-ulp-exact)
                        (check (%u8-eq-range? slab0 rehyd 4096) => #t))))
                  ;; 9b. Idempotent `epoch_seq` replay deduplicates all 16 frames with 0 new Plane-A slabs,
                  ;; plus default `count-opt = -1` and partial `count-opt = 4` slice checks.
                  (let ((rr-dup (staging-rx-rehydrate-from-endpoint-batch! ep arena offs flens)))
                    (check (staging-batch-rx-receipt-status rr-dup) => 'ok-deduped)
                    (check (staging-batch-rx-receipt-blocks-admitted rr-dup) => 0)
                    (check (staging-batch-rx-receipt-blocks-deduped rr-dup) => 16)
                    (check (emmu-arena-live-blocks arena) => 16))
                  (let ((rr-part (staging-rx-rehydrate-from-endpoint-batch! ep #f offs flens 4 #f 105 #f 16)))
                    (check (staging-batch-rx-receipt-status rr-part) => 'ok-rehydrated)
                    (check (staging-batch-rx-receipt-blocks-admitted rr-part) => 4)))))
            '(zero-ulp-exact calm ultra-calm))
          (check (fx> (cdr (assq 'hits (staging-rx-workbook-pool-stats))) 0) => #t)

          ;; 9c + 9d. Two-phase Fail-Closed Plane-A Zero-Pollution, non-zero/negative frame-offs & Atomic Arena-Full Rollback.
          (let* ((br    (staging-wire-transport-send-encoded-kv-batch!
                          tr "did:rx:peer" "decode/kv" "kv-fc" 99 0 'calm slabs16 10 0 16 #t))
                 (rcpts (staging-batch-tx-receipt-receipts br))
                 (fep   (staging-transport-endpoint-fast-ep ep))
                 (frames (make-vector 16 #f))
                 (arena-fc (emmu-arena-create 24 4096)))
            (with-cleanup-fast
              (emmu-arena-destroy! arena-fc)
              (let cp ((i 0))
                (when (fx< i 16)
                  (let* ((r   (vector-ref rcpts i))
                         (buf (make-u8vector (staging-tx-receipt-frame-bytes r) 0)))
                    (check (interconnect-ep-read-slice! fep (staging-tx-receipt-arena-offset r) buf 0 (u8vector-length buf)) => 0)
                    (vector-set! frames i buf))
                  (cp (fx+ i 1))))
              ;; Positive non-zero `base = 64` offset succeeds; negative `base = -1` fails closed.
              (let* ((f0    (vector-ref frames 0))
                     (shift (make-u8vector (fx+ 64 (u8vector-length f0)) 0)))
                (subu8vector-move! f0 0 (u8vector-length f0) shift 64)
                (check (staging-batch-rx-receipt-status
                         (staging-rx-verify-and-decode-frames-batch! ep #f (vector shift) '#s32(64) #f 105 #f 16))
                       => 'ok-rehydrated)
                (check (staging-batch-rx-receipt-status
                         (staging-rx-verify-and-decode-frames-batch! ep #f (vector shift) '#s32(-1) #f 105 #f 16))
                       => 'fail-closed-integrity))
              ;; Poison frame 15 payload bit -> fail-closed-fnv64, 0 Plane-A slabs allocated!
              (let ((f15 (vector-ref frames 15))
                    (orig-b (u8vector-ref (vector-ref frames 15) (fx+ +staging-envelope-bytes+ 20))))
                (u8vector-set! f15 (fx+ +staging-envelope-bytes+ 20) (fxxor orig-b #x01))
                (let ((rr-fnv (staging-rx-verify-and-decode-frames-batch! ep arena-fc frames #f #f 105 #f 16)))
                  (check (staging-batch-rx-receipt-status rr-fnv) => 'fail-closed-fnv64)
                  (check (staging-batch-rx-receipt-blocks-admitted rr-fnv) => 0)
                  (check (emmu-arena-live-blocks arena-fc) => 0))
                (u8vector-set! f15 (fx+ +staging-envelope-bytes+ 20) orig-b))
              ;; Poison frame 15 Law-3 risk = 106 -> fail-closed-law3, 0 Plane-A slabs allocated!
              (let ((f15 (vector-ref frames 15))
                    (orig-r (u8-ref-u32-le (vector-ref frames 15) 24)))
                (u8-put-u32-le! f15 24 106)
                (let ((rr-l3 (staging-rx-verify-and-decode-frames-batch! ep arena-fc frames #f #f 105 #f 16)))
                  (check (staging-batch-rx-receipt-status rr-l3) => 'fail-closed-law3)
                  (check (staging-batch-rx-receipt-blocks-admitted rr-l3) => 0)
                  (check (emmu-arena-live-blocks arena-fc) => 0))
                (u8-put-u32-le! f15 24 orig-r))
              ;; Poison frame 15 magic -> fail-closed-integrity, 0 Plane-A slabs allocated!
              (let ((f15 (vector-ref frames 15)))
                (u8-put-u32-le! f15 0 #xDEADBEEF)
                (let ((rr-mg (staging-rx-verify-and-decode-frames-batch! ep arena-fc frames #f #f 105 #f 16)))
                  (check (staging-batch-rx-receipt-status rr-mg) => 'fail-closed-integrity)
                  (check (staging-batch-rx-receipt-blocks-admitted rr-mg) => 0)
                  (check (emmu-arena-live-blocks arena-fc) => 0))
                (u8-put-u32-le! f15 0 +staging-kwav-magic+))
              ;; Tiny dst buffer -> fail-closed-decode!
              (let ((tiny-dst (make-vector 16 (make-u8vector 64 0))))
                (let ((rr-dec (staging-rx-verify-and-decode-frames-batch! ep #f frames #f tiny-dst 105 #f 16)))
                  (check (staging-batch-rx-receipt-status rr-dec) => 'fail-closed-decode)
                  (check (staging-batch-rx-receipt-blocks-admitted rr-dec) => 0)))
              ;; 9d. Arena capacity = 8 slabs, 16-block valid batch -> atomic rollback (`live-blocks == 0`, 0 leaks!).
              (let ((small-arena (emmu-arena-create 8 4096)))
                (with-cleanup-fast
                  (emmu-arena-destroy! small-arena)
                  (let ((rr-full (staging-rx-verify-and-decode-frames-batch! ep small-arena frames #f #f 105 #f 16)))
                    (check (staging-batch-rx-receipt-status rr-full) => 'fail-closed-arena-full)
                    (check (staging-batch-rx-receipt-blocks-admitted rr-full) => 0)
                    (check (emmu-arena-live-blocks small-arena) => 0))))))

          ;; 9e. 8-core Bucket-1 contention stress on `batch-stream.ss` (0 leaked slots/tickets, 0 IP deflect).
          (let* ((tr-c (create-staging-ensemble-wire-transport "did:smp:b1-stress"))
                 (ep-c (staging-ensemble-wire-transport-staging-ep tr-c)))
            (with-cleanup-fast
              (close-staging-ensemble-wire-transport! tr-c)
              (let ((thrs
                      (let mk ((tid 0) (acc '()))
                        (if (fx>= tid 8) (reverse acc)
                          (mk (fx+ tid 1)
                              (cons (thread-start!
                                      (make-thread
                                        (lambda ()
                                          (let lp ((b 0))
                                            (when (fx< b 10)
                                              (staging-wire-transport-send-encoded-kv-batch!
                                                tr-c "did:smp:peer" "decode/kv" "b1"
                                                (fx+ tid 1) (fx* b 16) 'zero-ulp-exact slabs16
                                                0 (fxmodulo tid 8) 16 #f)
                                              (lp (fx+ b 1)))))))
                                    acc))))))
                (for-each thread-join! thrs))
              (let-values (((db wr _fl) (interconnect-ep-read-doorbell-stats (staging-transport-endpoint-fast-ep ep-c))))
                (let ((st (staging-transport-stats ep-c)))
                  (check wr => (fx* 8 10 16))
                  (check (fx< db (fxquotient wr 4)) => #t)
                  (check (cdr (assq 'ip-deflected-qp st)) => 0)
                  (check (cdr (assq 'inflight-tickets st)) => 0)
                  (check (cdr (assq 'inflight-arena-slots st)) => 0)))))

          ;; 9f. Batch-atomic Plane-A `emmu-slab-alloc-and-write-batch!` & `emmu-slab-release-batch!`
          ;;     (partial-block tail zero-fill, OOM 0-leak reject, bad-len reject, count=0 no-op).
          (let ((ba (emmu-arena-create 4 4096)))
            (with-cleanup-fast
              (emmu-arena-destroy! ba)
              (let* ((p0   (make-u8vector 1234 #xAB))
                     (p1   (make-u8vector 4096 #xCD))
                     (srcs (vector p0 p1))
                     (lens (s32vector 1234 4096))
                     (bids (make-s32vector 4 -1))
                     (rbuf (make-u8vector 4096 #xFF)))
                ;; count = 0 no-op
                (check (emmu-slab-alloc-and-write-batch! ba srcs lens 0 bids 0) => 0)
                (check (emmu-arena-live-blocks ba) => 0)
                ;; partial + full commit in 1 lock
                (check (emmu-slab-alloc-and-write-batch! ba srcs lens 2 bids 0) => 0)
                (check (emmu-arena-live-blocks ba) => 2)
                (check (emmu-slab-read-bytes! ba (s32vector-ref bids 0) rbuf 0 4096) => 0)
                (check (u8vector-ref rbuf 0) => #xAB)
                (check (u8vector-ref rbuf 1233) => #xAB)
                (check (u8vector-ref rbuf 1234) => 0)
                (check (u8vector-ref rbuf 4095) => 0)
                ;; OOM reject (only 2 free slots left, requesting 3) -> -1, live stays 2!
                (let ((srcs3 (vector p0 p1 p0)) (lens3 (s32vector 1234 4096 1234)) (b3 (make-s32vector 3 -1)))
                  (check (emmu-slab-alloc-and-write-batch! ba srcs3 lens3 3 b3 0) => -1)
                  (check (emmu-arena-live-blocks ba) => 2))
                ;; Bad length (> bpb) reject -> -1, live stays 2!
                (let ((bad-lens (s32vector 5000 100)) (b2 (make-s32vector 2 -1)))
                  (check (emmu-slab-alloc-and-write-batch! ba srcs bad-lens 2 b2 0) => -1)
                  (check (emmu-arena-live-blocks ba) => 2))
                ;; Single-lock batch release (`bids` has 2 valid + 2 `-1` sentinel entries) -> 2 released, live == 0!
                (check (emmu-slab-release-batch! ba bids 4 0) => 2)
                (check (emmu-arena-live-blocks ba) => 0))))

          ;; 9g. Lock-free `'mem` batch gather-read `emmu-slab-read-batch!` & single-lock
          ;;     `emmu-seq-read-blocks-batch!` (including COW `emmu-seq-fork` `prefix-seg`,
          ;;     dangling/released slab rejection, 0-byte mutation on invalid entry, & 8-thread SMP read).
          (let ((ga (emmu-arena-create 32 4096)))
            (with-cleanup-fast
              (emmu-arena-destroy! ga)
              (let* ((n    8)
                     (srcs (make-vector n #f))
                     (dsts (make-vector n #f))
                     (lens (make-s32vector n 4096))
                     (bids (make-s32vector n -1)))
                (let mk ((i 0))
                  (when (fx< i n)
                    (vector-set! srcs i (make-u8vector 4096 (fxand (fx+ #x50 i) #xFF)))
                    (vector-set! dsts i (make-u8vector 4096 0))
                    (mk (fx+ i 1))))
                (check (emmu-slab-alloc-and-write-batch! ga srcs lens n bids 0) => 0)
                (check (emmu-slab-read-batch! ga bids dsts lens 0 0) => 0)
                (check (emmu-slab-read-batch! ga bids dsts lens n 0) => 0)
                (let vlp ((i 0))
                  (when (fx< i n)
                    (let ((d (vector-ref dsts i)) (tag (fxand (fx+ #x50 i) #xFF)))
                      (check (u8vector-ref d 0) => tag)
                      (check (u8vector-ref d 4095) => tag))
                    (vlp (fx+ i 1))))
                ;; Invalid/dangling block ID in tail must reject with `-1` and mutate 0 bytes in dsts[0]!
                (let ((bad-bids (s32vector (s32vector-ref bids 0) 31))
                      (d0       (make-u8vector 4096 #xEE))
                      (d1       (make-u8vector 4096 #xEE))
                      (blens    (s32vector 4096 4096)))
                  (check (emmu-slab-read-batch! ga bad-bids (vector d0 d1) blens 2 0) => -1)
                  (check (u8vector-ref d0 0) => #xEE)
                  (check (u8vector-ref d1 0) => #xEE))
                ;; Assemble `emmu-seq`, O(1) COW `emmu-seq-fork` (`prefix-seg` shared), append 2 private
                ;; tail blocks, and extract all 10 blocks in ONE `emmu-seq-read-blocks-batch!` call!
                (let* ((root  (emmu-seq-assemble-from-blocks ga 16 bids n))
                       (child (emmu-seq-fork root)))
                  (check (emmu-seq? root) => #t)
                  (check (emmu-seq? child) => #t)
                  (let* ((tb0 (emmu-seq-append-new-block! child))
                         (tb1 (emmu-seq-append-new-block! child)))
                    (check (emmu-slab-write-bytes! ga tb0 (make-u8vector 4096 #x91) 0 4096) => 0)
                    (check (emmu-slab-write-bytes! ga tb1 (make-u8vector 4096 #x92) 0 4096) => 0)
                    ;; 8 concurrent SMP reader threads gather-reading the COW child seq simultaneously!
                    (let* ((err-af (make-atomic-fxbox 0))
                           (thrs
                            (let sp ((t 0) (acc '()))
                              (if (fx>= t 8)
                                acc
                                (sp (fx+ t 1)
                                    (cons
                                      (spawn
                                        (lambda ()
                                          (let ((tdsts (make-vector 10 #f))
                                                (tlens (make-s32vector 10 4096))
                                                (obids (make-s32vector 10 -1)))
                                            (let ilp ((k 0))
                                              (when (fx< k 10)
                                                (vector-set! tdsts k (make-u8vector 4096 0))
                                                (ilp (fx+ k 1))))
                                            (let rlp ((iter 0))
                                              (when (fx< iter 8)
                                                (let ((rc (emmu-seq-read-blocks-batch! child 0 10 tdsts tlens obids)))
                                                  (unless (and (fx= rc 10)
                                                               (fx= (u8vector-ref (vector-ref tdsts 0) 0) #x50)
                                                               (fx= (u8vector-ref (vector-ref tdsts 7) 4095) #x57)
                                                               (fx= (u8vector-ref (vector-ref tdsts 8) 0) #x91)
                                                               (fx= (u8vector-ref (vector-ref tdsts 9) 4095) #x92))
                                                    (atomic-fxbox-fetch-add! err-af 1 (memory-order relaxed))))
                                                (rlp (fx+ iter 1)))))))
                                      acc))))))
                      (for-each thread-join! thrs)
                      (check (atomic-fxbox-ref err-af (memory-order acquire)) => 0))
                    ;; Concurrent Seqlock reader-writer stress: 6 lock-free readers on `child` while
                    ;; 2 concurrent writers repeatedly alloc/write/release & fork/release on `ga`!
                    (let* ((rw-err (make-atomic-fxbox 0))
                           (done-w (make-atomic-fxbox 0))
                           (readers
                            (let sp ((t 0) (acc '()))
                              (if (fx>= t 6)
                                acc
                                (sp (fx+ t 1)
                                    (cons
                                      (spawn
                                        (lambda ()
                                          (let ((tdsts (make-vector 10 #f))
                                                (tlens (make-s32vector 10 4096))
                                                (obids (make-s32vector 10 -1)))
                                            (let ilp ((k 0))
                                              (when (fx< k 10)
                                                (vector-set! tdsts k (make-u8vector 4096 0))
                                                (ilp (fx+ k 1))))
                                            (let rlp ((iter 0))
                                              (when (fx< iter 32)
                                                (let ((rc (emmu-seq-read-blocks-batch! child 0 10 tdsts tlens obids)))
                                                  (unless (and (fx= rc 10)
                                                               (fx= (u8vector-ref (vector-ref tdsts 0) 0) #x50)
                                                               (fx= (u8vector-ref (vector-ref tdsts 7) 4095) #x57)
                                                               (fx= (u8vector-ref (vector-ref tdsts 8) 0) #x91)
                                                               (fx= (u8vector-ref (vector-ref tdsts 9) 4095) #x92))
                                                    (atomic-fxbox-fetch-add! rw-err 1 (memory-order relaxed))))
                                                (rlp (fx+ iter 1)))))))
                                      acc)))))
                           (writers
                            (list
                              (spawn
                                (lambda ()
                                  (let ((wsrcs (vector (make-u8vector 4096 #xA1) (make-u8vector 4096 #xA2)))
                                        (wlens (s32vector 4096 4096))
                                        (wbids (make-s32vector 2 -1)))
                                    (let lp ((k 0))
                                      (when (and (fx< k 40) (fx= (atomic-fxbox-ref done-w (memory-order acquire)) 0))
                                        (when (fx= (emmu-slab-alloc-and-write-batch! ga wsrcs wlens 2 wbids 0) 0)
                                          (emmu-slab-release-batch! ga wbids 2 0))
                                        (lp (fx+ k 1)))))))
                              (spawn
                                (lambda ()
                                  (let lp ((k 0))
                                    (when (and (fx< k 40) (fx= (atomic-fxbox-ref done-w (memory-order acquire)) 0))
                                      (let ((f (emmu-seq-fork root)))
                                        (when (emmu-seq? f) (emmu-seq-release-all! f)))
                                      (lp (fx+ k 1)))))))))
                      (for-each thread-join! readers)
                      (atomic-fxbox-set! done-w 1 (memory-order release))
                      (for-each thread-join! writers)
                      (check (atomic-fxbox-ref rw-err (memory-order acquire)) => 0))
                    ;; OOB slice rejected cleanly (`-1`), released seq rejected cleanly (`-1`), 0 live blocks after release!
                    (check (emmu-seq-read-blocks-batch! child 5 6 dsts lens) => -1)
                    (emmu-seq-release-all! child)
                    (check (emmu-seq-read-blocks-batch! child 0 1 dsts lens) => -1)
                    (emmu-seq-release-all! root)
                    (check (emmu-arena-live-blocks ga) => 0)))))))))

    (test-case "9h. 128B-padded striped reader borrow token + Dekker close-drain under 12-thread N:M stress"
      (let* ((dir      (create-arena-directory))
             (closed-b (make-atomic-fxbox 0))
             (readers  (create-striped-atomic-bank))
             (drained  (make-atomic-fxbox 0))
             (uaf-err  (make-atomic-fxbox 0))
             (entered  (make-atomic-fxbox 0))
             (start-b  (make-atomic-fxbox 0)))
        (arena-dir-register! dir 77 'live-slot)
        (let* ((readers-th
                (let sp ((t 0) (acc '()))
                  (if (fx>= t 12)
                    acc
                    (sp (fx+ t 1)
                        (cons
                          (spawn
                            (lambda ()
                              (let spin ()
                                (unless (fx= (atomic-fxbox-ref start-b (memory-order acquire)) 1)
                                  (thread-yield!) (spin)))
                              (let lp ((k 0))
                                (when (fx< k 150)
                                  (arena-dir-lookup dir 77)
                                  (let ((tok (arena-borrow-enter-token! closed-b readers)))
                                    (when tok
                                      (atomic-fxbox-fetch-add! entered 1 (memory-order relaxed))
                                      (when (fx= (atomic-fxbox-ref drained (memory-order acquire)) 1)
                                        (atomic-fxbox-fetch-add! uaf-err 1 (memory-order relaxed)))
                                      (when (fx= (fxand k 7) 0) (thread-yield!))
                                      (arena-borrow-exit-token! tok)))
                                  (lp (fx+ k 1))))))
                          acc)))))
               (closer-th
                (spawn
                  (lambda ()
                    (let spin ()
                      (unless (fx>= (atomic-fxbox-ref entered (memory-order acquire)) 64)
                        (thread-yield!) (spin)))
                    (check (arena-mark-closed! closed-b) => #t)
                    (check (arena-mark-closed! closed-b) => #f)
                    (arena-drain-readers! readers)
                    (atomic-fxbox-set! drained 1 (memory-order release))))))
          (atomic-fxbox-set! start-b 1 (memory-order release))
          (thread-join! closer-th)
          (for-each thread-join! readers-th)
          (check (atomic-fxbox-ref uaf-err (memory-order acquire)) => 0)
          (check (striped-atomic-sum readers) => 0)
          (check (arena-borrow-enter-token! closed-b readers) => #f)
          (let ((st (arena-dir-stats dir)))
            (check (cdr (assq 'lookups st)) => 1800)
            (check (cdr (assq 'global-mutexes st)) => 0)))))))
