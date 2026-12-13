;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Integration & Security Tests for Round 9:
;;;   - Lever H13a: Dynamic lock-free atomic work-stealing multi-core batch
;;;     cursor (`_Atomic uint32_t next_idx`), contention-aware adaptive worker
;;;     governor (`pressure >= 80% -> serial`, `>= 50% -> <= 4`), bit-exact
;;;     CRC32C-64 parity vs serial, tamper fail-closed, and pool telemetry.
;;;   - Lever H14a: Bi-temporal Causal Merkle KV-Prefix SHA-256 DAG, zone-
;;;     isolated BPE domain separation, O(log M) exact binary-search divergence,
;;;     bi-temporal retraction cutting dirty block + ALL causal descendants
;;;     (immune branches intact), `< 512`-token anti-negative-ROI skip gate,
;;;     Bit-30 opcode-12 (`MERKLE_KV_PROBE`) codec, and live Lane-0 mTLS probe.
;;;
;;; Grounded in `ActorWorkStealAndMerkleKvSafety.lean` (10/10) and CBMC
;;; `dev/proofs/cbmc/merkle-kv-and-worksteal-c11/harness.c` (7/7 mutants).

(import :std/test
        :std/actor
        :std/io
        :std/net/address
        :std/os/pid
        :std/string/utf8
        :std/time/time
        :std/ensemble/keystore/interface
        :std/ensemble/keystore/memory
        :std/ensemble/ucan/interface
        :std/ensemble/ucan/context
        :std/ensemble/ucan/ext
        :tao3k/kontinuum/runtime/emmu-kv/features/wire-frame-codec/codec
        :tao3k/kontinuum/runtime/emmu-kv/features/wire-frame-codec/fast-rpc
        :tao3k/kontinuum/runtime/residency/features/ensemble-host/host
        :tao3k/kontinuum/runtime/emmu-kv/features/branch-lease-lane/lane
        :tao3k/kontinuum/runtime/residency/features/shm-slab-lane/lane
        :tao3k/kontinuum/runtime/residency/features/offheap-session/merkle-kv-prefix)

(export actor-worksteal-and-merkle-kv-test)

(def %pass (string->utf8 "kont-r9-mkv-test-pass"))

(def (%al al k (defval #f))
  (let ((p (and (list? al) (assq k al))))
    (if p (cdr p) defval)))

(def (%tmp-ring prefix)
  (string-append "/tmp/" prefix "-" (number->string (getpid)) "-"
                 (number->string (inexact->exact (floor (* (time->seconds (current-time)) 1000000.0))))
                 ".ring"))

(def (%make-node-host root-cap root-did expire)
  (let* ((ks (make-memory-keystore %pass))
         (did (Keystore-generate-key! ks))
         (cap (open-capability-context ":memory:" ks)))
    (CapabilityContext-add-root! cap root-did)
    (CapabilityContext-add-output-anchor!
      cap (CapabilityContext-grant! root-cap DELEGATE root-did did "/" expire))
    (values ks cap did (open-ensemble-actor-host did cap))))

(def (%flip-file-byte! (path : :string) offset (mask : :fixnum))
  (let ((p (open-file [path: path direction: 'input-output create: #f truncate: #f])))
    (dynamic-wind void
      (lambda ()
        (input-port-byte-position p offset)
        (let ((b (read-u8 p)))
          (output-port-byte-position p offset)
          (write-u8 (fxxor (:- b :fixnum) mask) p)
          (force-output p)))
      (lambda () (close-port p)))))

(def (%make-synth-chain (n : :fixnum) (seed : :fixnum) (zone-fn : :procedure)
                        model-digest: (md #x00a1b2c3d4e5f607)
                        quant-mode: (qm 4))
  (let ((z (make-u32vector n))
        (d (make-u64vector n))
        (k (make-u64vector n)))
    (do ((i 0 (fx+ i 1))) ((fx= i n))
      (u32vector-set! z i (zone-fn i))
      (u64vector-set! d i (bitwise-and (+ (* (+ i 1) #x9e3779b97f4a7c15) (* seed #x10001))
                                       #xffffffffffffffff))
      (u64vector-set! k i (+ 100 i)))
    (values z d k (merkle-kv-compute-chain md qm z d count: n))))

(def actor-worksteal-and-merkle-kv-test
  (test-suite "H13a Dynamic Work-Stealing Batch & H14a Bi-Temporal Causal Merkle KV-Prefix"

    (test-case "H13a adaptive worker clamp, dynamic work-steal parity, telemetry & tamper reject"
      ;; Pure governor thresholds
      (check (shm-par-choose-workers 256 262144 0 8) => 8)
      (check (shm-par-choose-workers 256 262144 49 8) => 8)
      (check (shm-par-choose-workers 256 262144 50 8) => 4)
      (check (shm-par-choose-workers 256 262144 79 8) => 4)
      (check (shm-par-choose-workers 256 262144 80 8) => 1)
      (check (shm-par-choose-workers 256 262144 100 8) => 1)
      (check (shm-par-choose-workers 1 262144 0 8) => 1)
      (check (shm-par-choose-workers 4 1024 0 8) => 1)

      ;; 64 x 256 KiB = 16 MiB ring: verify bit-exact CRC32C-64 parity w=1 == w=4 == w=8
      (let* ((rp (%tmp-ring "kont-h13a-ws"))
             (cnt 64)
             (blen 262144)
             (r (open-shm-slab-ring! rp region-id: 91 n-slots: cnt slot-bytes: blen create?: #t)))
        (dynamic-wind void
          (lambda ()
            (let* ((st0 (shm-par-pool-stats))
                   (out1 (shm-ring-fill-seal-batch! r cnt #x31 blen stream-id: 5 base-block-idx: 0 audit-0ulp?: #t))
                   (dig1 (let ((v (make-u64vector cnt)))
                           (do ((i 0 (fx+ i 1))) ((fx= i cnt) v)
                             (u64vector-set! v i (u64vector-ref out1 (fx+ (fx* i 4) 2)))))))
              (check (u64vector? out1) => #t)
              (check (shm-ring-consume-batch! r (vector 91 5 cnt out1) audit-0ulp?: #t auto-recycle?: #t) => cnt)
              ;; High-pressure adaptive call MUST clamp to serial
              (let ((out-hi (shm-ring-fill-seal-batch-adaptive!
                              r cnt #x31 blen stream-id: 5 base-block-idx: 0
                              audit-0ulp?: #t pressure-pct: 85 max-workers: 8)))
                (check (u64vector? out-hi) => #t)
                (do ((i 0 (fx+ i 1))) ((fx= i cnt))
                  (check (u64vector-ref out-hi (fx+ (fx* i 4) 2)) => (u64vector-ref dig1 i)))
                (check (shm-ring-consume-batch-adaptive!
                         r (vector 91 5 cnt out-hi) audit-0ulp?: #t auto-recycle?: #t
                         pressure-pct: 85 max-workers: 8) => cnt))
              ;; Idle adaptive calls at w=4 and w=8 match serial digests bit-for-bit
              (for-each
                (lambda (mw)
                  (let ((outp (shm-ring-fill-seal-batch-adaptive!
                                r cnt #x31 blen stream-id: 5 base-block-idx: 0
                                audit-0ulp?: #t pressure-pct: 10 max-workers: mw)))
                    (check (u64vector? outp) => #t)
                    (do ((i 0 (fx+ i 1))) ((fx= i cnt))
                      (check (u64vector-ref outp (fx+ (fx* i 4) 2)) => (u64vector-ref dig1 i)))
                    (check (shm-ring-consume-batch-adaptive!
                             r (vector 91 5 cnt outp) audit-0ulp?: #t auto-recycle?: #t
                             pressure-pct: 10 max-workers: mw) => cnt)))
                '(4 8))
              ;; Native Actor-Fanout pool telemetry proves multi-core fan-out & serial clamping ran
              (let ((st1 (shm-par-pool-stats)))
                (check (> (- (%al st1 'dispatches 0) (%al st0 'dispatches 0)) 0) => #t)
                (check (> (- (%al st1 'total-slices 0) (%al st0 'total-slices 0)) 0) => #t)
                (check (> (- (%al st1 'helper-slots 0) (%al st0 'helper-slots 0)) 0) => #t)
                (check (>= (- (%al st1 'clamped-serial 0) (%al st0 'clamped-serial 0)) 2) => #t))
              ;; Single-bit tamper inside slot 37 rejected fail-closed with 0 leaked pins
              (let* ((outt (shm-ring-fill-seal-batch-adaptive!
                             r cnt #x44 blen stream-id: 6 base-block-idx: 0
                             audit-0ulp?: #t pressure-pct: 0 max-workers: 8))
                     (slbl (u64vector-ref outt (fx+ (fx* 37 4) 1)))
                     (sl   (:- (bitwise-and (arithmetic-shift slbl -32) #xffffffff) :fixnum))
                     (off  (+ (shm-ring-slot-file-offset r sl) 131072)))
                (%flip-file-byte! rp off #x01)
                (check (shm-ring-consume-batch-adaptive!
                         r (vector 91 6 cnt outt) audit-0ulp?: #t auto-recycle?: #t
                         pressure-pct: 0 max-workers: 8) => (fx- cnt 1))
                (check (%al (shm-ring-stats r) 'total-pins -1) => 0))))
          (lambda () (close-shm-slab-ring! r unlink?: #t)))))

    (test-case "H14a Causal Merkle KV chain determinism, zone-isolated BPE, O(log M) divergence & cut"
      ;; Anti-negative-ROI prompt threshold (< 512 tokens skipped)
      (check (merkle-kv-should-probe? 0) => #f)
      (check (merkle-kv-should-probe? 511) => #f)
      (check (merkle-kv-should-probe? 512) => #t)
      (check (merkle-kv-should-probe? 131072) => #t)

      (let-values (((z1 d1 _k1 c1) (%make-synth-chain 16 1 (lambda (i) (if (fx< i 8) 0 1))))
                   ((_z2 _d2 _k2 c1-dup) (%make-synth-chain 16 1 (lambda (i) (if (fx< i 8) 0 1))))
                   ((_z3 _d3 _k3 c-zone) (%make-synth-chain 16 1 (lambda (i) (if (fx< i 8) 0 2))))
                   ((_z4 _d4 _k4 c-model) (%make-synth-chain 16 1 (lambda (i) (if (fx< i 8) 0 1))
                                                             model-digest: #xdeadbeef))
                   ((_z5 _d5 _k5 c-quant) (%make-synth-chain 16 1 (lambda (i) (if (fx< i 8) 0 1))
                                                             quant-mode: 8)))
        ;; Determinism
        (check (equal? c1 c1-dup) => #t)
        ;; Zone-isolated BPE: same block digests, zone flips at block 8 -> exact divergence = 8
        (check (merkle-kv-first-divergence c1 c-zone) => 8)
        ;; Model digest & quantization mode domain separation -> diverge at block 0
        (check (merkle-kv-first-divergence c1 c-model) => 0)
        (check (merkle-kv-first-divergence c1 c-quant) => 0)
        ;; Exhaustive O(log M) binary search across EVERY divergence position 0..16
        (do ((div 0 (fx+ div 1))) ((fx> div 16))
          (let ((dm (make-u64vector 16)))
            (do ((i 0 (fx+ i 1))) ((fx= i 16))
              (u64vector-set! dm i (if (fx= i div)
                                     (bitwise-xor (u64vector-ref d1 i) #x55)
                                     (u64vector-ref d1 i))))
            (let ((cm (merkle-kv-compute-chain #x00a1b2c3d4e5f607 4 z1 dm count: 16)))
              (check (merkle-kv-first-divergence c1 cm count: 16) => div)))))

      ;; Bi-temporal retraction cuts dirty block AND all descendants (zero LMCache #3238)
      (let ((kts (u64vector 10 20 30 40 50 60))
            (zns (u32vector  0  1  2  3  0  1)))
        (check (merkle-kv-valid-prefix-len kts zns 100 0) => 6)
        (check (merkle-kv-valid-prefix-len kts zns 100 (arithmetic-shift 1 2)) => 2) ;; drops 2,3,4,5
        (check (merkle-kv-valid-prefix-len kts zns 35 0) => 3)                      ;; drops 3,4,5 (kt>35)
        (check (merkle-kv-valid-prefix-len kts zns 100 (arithmetic-shift 1 0)) => 0)
        ;; Immune branch (only zones 0 & 4, kt <= 30) stays 100% intact
        (let ((ikts (u64vector 10 15 20 25))
              (izns (u32vector  0  4  4  0)))
          (check (merkle-kv-valid-prefix-len ikts izns 35 (arithmetic-shift 1 2)) => 4))))

    (test-case "H14a Bit-30 opcode-12 MERKLE_KV_PROBE codec roundtrip (48B root + sampled)"
      (let* ((root (make-u8vector 32 #xab))
             (framed (cdr (encode-fast-rpc-merkle-probe "kv/p" root 256 9999 1 #f #f 42 +frpc-flag-req+)))
             (body-len (fxand (decode-u32-be framed 0) #x3fffffff)))
        ;; Header(10) + actor("kv/p"=4) + exact 48B Merkle root payload = 62B
        (check body-len => (fx+ 10 4 48))
        (let-values (((aname msg) (decode-fast-rpc-body "did:peer:1" framed body-len 4)))
          (check aname => "kv/p")
          (check (fast-rpc-opcode msg) => +frpc-op-merkle-kv-probe+)
          (check (fast-rpc-seqno msg) => 42)
          (let ((pl (fast-rpc-payload msg)))
            (check (equal? (mkv-probe-root32 pl) root) => #t)
            (check (mkv-probe-count pl) => 256)
            (check (mkv-probe-kt pl) => 9999)
            (check (mkv-probe-flags pl) => 1)
            (check (mkv-probe-sample-idxs pl) => #f))))
      ;; Sampled probe with 2 checkpoints
      (let* ((root (make-u8vector 32 #x11))
             (sidx (u32vector 15 191))
             (shsh (make-u8vector 64 #x22))
             (_ (u8vector-set! shsh 32 #x33))
             (framed (cdr (encode-fast-rpc-merkle-probe "kv/p" root 256 77 1 sidx shsh 9 +frpc-flag-req+)))
             (body-len (fxand (decode-u32-be framed 0) #x3fffffff)))
        (check body-len => (fx+ 10 4 48 (fx* 2 36)))
        (let-values (((_a msg) (decode-fast-rpc-body "did:peer:1" framed body-len 4)))
          (let ((pl (fast-rpc-payload msg)))
            (check (u32vector-ref (mkv-probe-sample-idxs pl) 0) => 15)
            (check (u32vector-ref (mkv-probe-sample-idxs pl) 1) => 191)
            (check (u8vector-ref (mkv-probe-sample-hashes pl) 0) => #x22)
            (check (u8vector-ref (mkv-probe-sample-hashes pl) 32) => #x33)))))

    (test-case "H14a live Lane-0 mTLS probe: 48B 64MiB full-hit, exact partial cut & zone retraction"
      (let* ((expire (+ (current-time-seconds) 3600))
             (rks (make-memory-keystore %pass)) (rdid (Keystore-generate-key! rks))
             (rcap (open-capability-context ":memory:" rks))
             (n 256) ;; 256 x 256 KiB = 64 MiB (128K-token context analog)
             (idx (new-merkle-kv-index))
             (pa #f))
        ;; Branch A: zone 0 on [0..39], zone 5 on [40..255]
        ;; Branch B (immune sibling): shares exact prefix [0..39], zone 6 on [40..255]
        (let-values (((za da ka ca) (%make-synth-chain n 1 (lambda (i) (if (fx< i 40) 0 5))))
                     ((zb db kb cb) (%make-synth-chain n 1 (lambda (i) (if (fx< i 40) 0 6))))
                     ((_ck _cc _cdid chost) (%make-node-host rcap rdid expire))
                     ((_wk _wc wdid whost) (%make-node-host rcap rdid expire)))
          ;; Partial candidate sharing exact [0..191] with Branch A, diverging at block 192
          (let ((dp (make-u64vector n)))
            (do ((i 0 (fx+ i 1))) ((fx= i n))
              (u64vector-set! dp i (if (fx= i 192)
                                     (bitwise-xor (u64vector-ref da i) #xff)
                                     (u64vector-ref da i))))
            (let ((cp (merkle-kv-compute-chain #x00a1b2c3d4e5f607 4 za dp count: n))
                  (cmiss (let-values (((_z _d _k c) (%make-synth-chain n 99 (lambda (_i) 9)))) c)))
              (dynamic-wind void
                (lambda ()
                  (check (merkle-kv-register-chain! idx "branch-A" ca za ka) => n)
                  (check (merkle-kv-register-chain! idx "branch-B" cb zb kb) => n)
                  (let ((waddr (ensemble-host-listen! whost (InetAddress localhost4 0))))
                    (set! pa (spawn-merkle-kv-probe-actor! whost idx actor-name: "kv/mkv"))
                    (ensemble-host-connect! chost wdid (list waddr))
                    ;; 1. Short prompt (< 512 tokens) skips probe completely (0 B, 0 RTT)
                    (let-values (((st ml _kt wb rtts)
                                  (merkle-kv-probe-peer! chost wdid ca actor-name: "kv/mkv"
                                                         prompt-tokens: 256)))
                      (check st => 'skip-short-prompt)
                      (check ml => 0) (check wb => 0) (check rtts => 0))
                    ;; 2. Full hit: 64 MiB deduplicated via single 1-RTT 48-byte probe!
                    (let-values (((st ml _kt wb rtts)
                                  (merkle-kv-probe-peer! chost wdid ca actor-name: "kv/mkv"
                                                         prompt-tokens: 131072)))
                      (check st => 'full-hit)
                      (check ml => 256)
                      (check wb => 48)
                      (check rtts => 1))
                    ;; 3. Partial divergence at block 192 -> exact 192 hit, only 64 suffix blocks missing (75% saved)
                    (let-values (((st ml _kt _wb rtts)
                                  (merkle-kv-probe-peer! chost wdid cp actor-name: "kv/mkv"
                                                         prompt-tokens: 131072)))
                      (check st => 'partial-hit)
                      (check ml => 192)
                      (check (<= rtts 3) => #t)
                      (let-values (((skip miss _pct) (merkle-kv-filter-missing-blocks n ml)))
                        (check skip => 192)
                        (check miss => 64)))
                    ;; 4. Complete miss
                    (let-values (((st ml _kt _wb _rtts)
                                  (merkle-kv-probe-peer! chost wdid cmiss actor-name: "kv/mkv"
                                                         prompt-tokens: 8192)))
                      (check st => 'miss)
                      (check ml => 0))
                    ;; 5. Bi-temporal retraction of zone 5 cuts Branch A at block 40 (drops 216 blocks),
                    ;;    leaving immune sibling Branch B 100% FULL HIT!
                    (check (merkle-kv-retract-zones! idx (arithmetic-shift 1 5)) => 216)
                    ;; Root-only probe reports explicit `'retracted`
                    (let-values (((st ml _kt wb rtts)
                                  (merkle-kv-probe-peer! chost wdid ca actor-name: "kv/mkv"
                                                         prompt-tokens: 131072 resolve-partial?: #f)))
                      (check st => 'retracted)
                      (check ml => 0) (check wb => 48) (check rtts => 1))
                    ;; Partial-resolved probe recovers exact shared valid prefix [0..39] (40 blocks)
                    (let-values (((st ml _kt _wb _rtts)
                                  (merkle-kv-probe-peer! chost wdid ca actor-name: "kv/mkv"
                                                         prompt-tokens: 131072 resolve-partial?: #t)))
                      (check st => 'partial-hit)
                      (check ml => 40))
                    ;; Immune Branch B remains exact 256-block full hit in 1 RTT / 48 B!
                    (let-values (((st ml _kt wb rtts)
                                  (merkle-kv-probe-peer! chost wdid cb actor-name: "kv/mkv"
                                                         prompt-tokens: 131072)))
                      (check st => 'full-hit)
                      (check ml => 256) (check wb => 48) (check rtts => 1))
                    ;; Local O(log M) match agrees identically
                    (let-values (((la ma) (merkle-kv-match-local idx ca))
                                 ((lb mb) (merkle-kv-match-local idx cb)))
                      (check la => 'partial-hit) (check ma => 40)
                      (check lb => 'full-hit) (check mb => 256))))
                (lambda ()
                  (when pa (stop-merkle-kv-probe-actor! pa))
                  (with-catch void (lambda () (ensemble-host-close! chost)))
                  (with-catch void (lambda () (ensemble-host-close! whost))))))))))))
