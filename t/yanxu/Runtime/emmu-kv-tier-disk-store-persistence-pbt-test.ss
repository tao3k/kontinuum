;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: `:tao3k/kontinuum/t/yanxu/Runtime/emmu-kv-tier-disk-store-persistence-pbt-test`
;;; File: `t/yanxu/Runtime/emmu-kv-tier-disk-store-persistence-pbt-test.ss`
;;;
;;; Feature Scope — Declarative `Std.Testing` Property, Complexity, Benchmark &
;;; Adversarial Red-Team/Blue-Team Verification Suite for
;;; `:tao3k/kontinuum/runtime/emmu-kv/tier-disk-store`:
;;;   1. Exact-once atomic `emmu-disk-store-destroy!` fence and fail-closed
;;;      post-destroy rejection across persist, load, prefix, and chain-key APIs.
;;;   2. ADR-0017 2-hex-char sharded layout `<root>/<hex[0..1]>/<hex>.kslab`,
;;;      startup stale `.tmp.*` sweep, startup LRU trim to `max-bytes`, and
;;;      strict 64-byte `"KONTSLB1"` header validation (reserved word, version,
;;;      geometry, trailing bytes, payload SHA-256) + `lstat` symlink rejection
;;;      returning `-2` with `0` HBM slab leaks.
;;;   3. Checked HBM slab read/write custody: failed HBM read (closed arena or
;;;      invalid block) never poisons disk storage; mismatched block-size arena
;;;      fails closed; prefix load rollback leaves `0` leaked HBM slabs.
;;;   4. Exact disk byte-budget conservation (`used-bytes == index-bytes <= max-bytes`)
;;;      across fresh puts, stale-index overwrite reconciliation, oversized entry
;;;      rejection prior to eviction, LRU eviction, and zero orphan `.tmp.*` files.
;;;   5. Bounds-checked `key-off` and `toks` inputs, tracked CLOS-MOP
;;;      `EmmuKvTierDiskStoreEngine.` specialization & contract composition,
;;;      O(1) metric/budget query complexity law, and hot-path persist/load bench.

(import :std/test
        :std/os/pid
        :std/sync/atomic
        (only-in :tao3k/kontinuum/std/contracts/objects
                 engine-contract-admissible? engine-capabilities engine-specialize
                 EpistemicServingRegime. ColdNoveltyServingRegime.)
        :tao3k/kontinuum/std/testing/types
        :tao3k/kontinuum/std/testing/objects
        :tao3k/kontinuum/std/testing/macros
        :tao3k/kontinuum/runtime/substrate-bridge/emmu-slab-arena
        :tao3k/kontinuum/runtime/emmu-kv/tier-disk-store)

(export emmu-kv-tier-disk-store-spec-pbt-test
        emmu-kv-tier-disk-store-adversarial-test)

(def *tmp-dir-seq* (make-atomic-fxbox 0))
(def *registered-tmp-dirs* '())

(def (%rm-rf! (path : :string))
  (when (file-exists? path)
    (let ((p (open-process (list path: "/bin/rm" arguments: (list "-rf" path)))))
      (process-status p)
      (close-port p))))

(def (%mk-temp-dir (tag : :string))
  (let ((n (atomic-fxbox-fetch-add! *tmp-dir-seq* 1 (memory-order relaxed))))
    (string-append "/tmp/kont-tier-disk-pbt-" tag "-"
                   (number->string (getpid)) "-" (number->string n))))

(def (%register-tmp-dir! (dir : :string))
  (set! *registered-tmp-dirs* (cons dir *registered-tmp-dirs*))
  dir)

(def (%cleanup-registered-tmp-dirs!)
  (for-each %rm-rf! *registered-tmp-dirs*)
  (set! *registered-tmp-dirs* '()))

(def (%bytes->hex64 (u : :u8vector) (off : :fixnum))
  (let ((hex "0123456789abcdef")
        (out (make-string 64)))
    (let lp ((i 0))
      (when (fx< i 32)
        (let ((v (u8vector-ref u (fx+ off i))))
          (string-set! out (fx* i 2) (string-ref hex (fxarithmetic-shift-right v 4)))
          (string-set! out (fx+ (fx* i 2) 1) (string-ref hex (fxand v 15))))
        (lp (fx+ i 1))))
    out))

(def (%shard-entry-path (dir : :string) (h64 : :string))
  (string-append dir "/" (substring h64 0 2) "/" h64 ".kslab"))

(def (%count-tmp-files-recursive (dir : :string))
  (let ((cnt 0))
    (with-catch void
      (lambda ()
        (for-each
         (lambda (fn)
           (let ((full (string-append dir "/" fn)))
             (cond
               ((string-prefix? ".tmp." fn) (set! cnt (fx+ cnt 1)))
               ((let ((fi (with-catch (lambda (_) #f) (lambda () (file-info full #f)))))
                  (and fi (eq? (file-info-type fi) 'directory)))
                (set! cnt (fx+ cnt (%count-tmp-files-recursive full)))))))
         (directory-files dir))))
    cnt))

(def (%fill-pattern-seq! (a : emmu-slab-arena) (n-blks : :fixnum) (seed : :fixnum))
  (let* ((bpb (emmu-slab-arena-bytes-per-block a))
         (seq (emmu-seq-create a n-blks))
         (buf (make-u8vector bpb 0)))
    (let lp ((b 0))
      (when (fx< b n-blks)
        (let ((bid (emmu-seq-append-new-block! seq)))
          (let fill ((i 0))
            (when (fx< i bpb)
              (u8vector-set! buf i (fxand (fx+ (fx* (fx+ b seed) 31) i) 255))
              (fill (fx+ i 1))))
          (emmu-slab-write-bytes! a bid buf 0 bpb))
        (lp (fx+ b 1))))
    seq))

(def (%make-tokens (n : :fixnum) (base : :fixnum))
  (let ((v (make-u32vector n 0)))
    (let lp ((i 0))
      (when (fx< i n)
        (u32vector-set! v i (fx+ base i))
        (lp (fx+ i 1))))
    v))

(def (%check-conservation! (ds : emmu-disk-store))
  (let ((used (emmu-disk-store-used-bytes ds))
        (idxb (emmu-disk-store-index-bytes ds))
        (maxb (emmu-disk-store-max-bytes ds)))
    (and (fx= used idxb)
         (fx>= used 0)
         (fx<= used maxb))))

;; ============================================================================
;; Suite 1: Declarative `Std.Testing` Spec (PBT + O-const Complexity + Hot Bench)
;; ============================================================================

(define-algorithm-spec EmmuKvTierDiskStoreSpec. [AlgorithmVerificationSpec.]
  (engine: EmmuKvTierDiskStoreEngine.)
  (feature: 'emmu-kv-tier-disk-store)
  (zero-ulp?: #t)

  (properties
    (property "sharded-persist-reload-parity-domain-isolation-and-conservation" (spec)
      (trials: 16)
      (seed: 43001)
      ((nb   (gen-fixnum-range 1 4))
       (seed (gen-fixnum-range 1 200)))
      (let* ((dir (%mk-temp-dir "prop-basic"))
             (bpb 512)
             (tpb 4)
             (entry-b (fx+ 64 bpb))
             (a (emmu-arena-create 16 bpb))
             (ds (emmu-disk-store-create dir (fx* (fx+ nb 2) entry-b) bpb tpb 4 0 0))
             (toks (%make-tokens (fx* nb tpb) (fx+ 100 seed)))
             (seq (%fill-pattern-seq! a nb seed)))
        (unwind-protect
          (let* ((w1 (emmu-disk-store-put-seq-prefix! ds seq toks (fx* nb tpb) "tenant-a|m1"))
                 (w2 (emmu-disk-store-put-seq-prefix! ds seq toks (fx* nb tpb) "tenant-a|m1"))
                 (out (make-u32vector 1 0))
                 (miss (emmu-disk-store-load-prefix! ds a 8 toks (fx* nb tpb) "tenant-b|m1" out))
                 (hit  (emmu-disk-store-load-prefix! ds a 8 toks (fx* nb tpb) "tenant-a|m1" out))
                 (ok-bytes?
                  (and hit
                       (fx= (emmu-seq-block-count hit) nb)
                       (let ((b0-orig (make-u8vector bpb 0))
                             (b0-load (make-u8vector bpb 0)))
                         (emmu-slab-read-bytes! a (emmu-seq-block-at seq 0) b0-orig 0 bpb)
                         (emmu-slab-read-bytes! a (emmu-seq-block-at hit 0) b0-load 0 bpb)
                         (equal? b0-orig b0-load)))))
            (when hit (emmu-seq-release-all! hit))
            (emmu-seq-release-all! seq)
            (and (fx= w1 nb)
                 (fx= w2 0)
                 (fx>= (emmu-disk-store-dedup-skips ds) nb)
                 (not miss)
                 ok-bytes?
                 (%check-conservation! ds)
                 (fx= (emmu-arena-live-blocks a) 0)
                 (fx= (%count-tmp-files-recursive dir) 0)))
          (begin
            (emmu-disk-store-destroy! ds)
            (emmu-arena-destroy! a)
            (%rm-rf! dir)))))

    (property "budget-conservation-across-stale-overwrite-oversized-reject-lru-and-startup-trim" (spec)
      (trials: 12)
      (seed: 43002)
      ((cap  (gen-fixnum-range 2 3))
       (seed (gen-fixnum-range 5 190)))
      (let* ((dir (%mk-temp-dir "prop-budget"))
             (bpb 256)
             (tpb 4)
             (entry-b (fx+ 64 bpb))
             (a (emmu-arena-create 16 bpb))
             (ds (emmu-disk-store-create dir (fx* cap entry-b) bpb tpb 4 0 0))
             (nb (fx+ cap 2))
             (toks (%make-tokens (fx* nb tpb) (fx+ 200 seed)))
             (seq (%fill-pattern-seq! a nb seed))
             (keys (make-u8vector (fx* nb 32) 0)))
        (unwind-protect
          (begin
            (emmu-disk-store-derive-chain-keys! ds toks (fx* nb tpb) "budget|v1" keys nb)
            (let* ((r0 (emmu-disk-store-put-block-keyed! ds seq 0 keys 0))
                   (r1 (emmu-disk-store-put-block-keyed! ds seq 1 keys 32))
                   (h0 (%bytes->hex64 keys 0))
                   (p0 (%shard-entry-path dir h0)))
              (delete-file p0)
              (let* ((r0b (emmu-disk-store-put-block-keyed! ds seq 0 keys 0))
                     (c-after-reput (%check-conservation! ds))
                     (used-after-reput (emmu-disk-store-used-bytes ds)))
                (let lp ((i 2))
                  (when (fx< i nb)
                    (emmu-disk-store-put-block-keyed! ds seq i keys (fx* i 32))
                    (lp (fx+ i 1))))
                (let* ((ev1 (emmu-disk-store-evictions ds))
                       (c-after-evict (%check-conservation! ds)))
                  (emmu-disk-store-destroy! ds)
                  (let* ((ds-small (emmu-disk-store-create dir entry-b bpb tpb 4 0 0))
                         (c-trim (%check-conservation! ds-small))
                         (cnt-trim (emmu-disk-store-entry-count ds-small))
                         (ds-tiny (emmu-disk-store-create dir (fx- entry-b 1) bpb tpb 4 0 0))
                         (r-over (emmu-disk-store-put-block-keyed! ds-tiny seq 0 keys 0))
                         (c-tiny (%check-conservation! ds-tiny)))
                    (emmu-disk-store-destroy! ds-small)
                    (emmu-disk-store-destroy! ds-tiny)
                    (emmu-seq-release-all! seq)
                    (and (fx= r0 1) (fx= r1 1) (fx= r0b 1)
                         c-after-reput
                         (fx= used-after-reput (fx* 2 entry-b))
                         (fx>= ev1 1)
                         c-after-evict
                         c-trim
                         (fx= cnt-trim 1)
                         (fx= r-over -1)
                         c-tiny
                         (fx= (emmu-arena-live-blocks a) 0)
                         (fx= (%count-tmp-files-recursive dir) 0)))))))
          (begin
            (emmu-disk-store-destroy! ds)
            (emmu-arena-destroy! a)
            (%rm-rf! dir))))))

  (complexity
    (law "used-bytes-and-entry-count-telemetry-O1" (spec)
      (class: 'O-const)
      (sizes: (8 32 128 512))
      (setup: (n)
        (let* ((dir (%register-tmp-dir! (%mk-temp-dir "cplx")))
               (bpb 256)
               (tpb 4)
               (entry-b (fx+ 64 bpb))
               (a (emmu-arena-create 8 bpb))
               (ds (emmu-disk-store-create dir (fx* (fx+ n 8) entry-b) bpb tpb 4 0 0))
               (seq (%fill-pattern-seq! a 1 3))
               (key (make-u8vector 32 0)))
          (let lp ((i 0))
            (when (fx< i n)
              (u8vector-set! key 0 (fxand i 255))
              (u8vector-set! key 1 (fxand (fxarithmetic-shift-right i 8) 255))
              (emmu-disk-store-put-block-keyed! ds seq 0 key 0)
              (lp (fx+ i 1))))
          (emmu-seq-release-all! seq)
          (emmu-arena-destroy! a)
          ds))
      (op: (ds _n)
        (let lp ((k 0) (acc 0))
          (if (fx>= k 200)
            acc
            (lp (fx+ k 1)
                (fx+ acc (fx+ (emmu-disk-store-used-bytes ds)
                              (emmu-disk-store-entry-count ds)))))))))

  (benchmarks
    (benchmark "sharded-disk-dedup-hit-and-verified-load-hot" (spec)
      (iters: 80)
      (warmup: 10)
      (samples: 3)
      (setup: ()
        (let* ((dir (%register-tmp-dir! (%mk-temp-dir "bench")))
               (bpb 4096)
               (tpb 16)
               (entry-b (fx+ 64 bpb))
               (a (emmu-arena-create 16 bpb))
               (ds (emmu-disk-store-create dir (fx* 8 entry-b) bpb tpb 4 0 0))
               (seq (%fill-pattern-seq! a 1 19))
               (key (make-u8vector 32 7)))
          (emmu-disk-store-put-block-keyed! ds seq 0 key 0)
          (vector ds a seq key)))
      (op: (fx)
        (let ((ds (vector-ref fx 0))
              (a  (vector-ref fx 1))
              (seq (vector-ref fx 2))
              (key (vector-ref fx 3)))
          (emmu-disk-store-put-block-keyed! ds seq 0 key 0)
          (let ((bid (emmu-disk-store-load-block-keyed! ds a key 0)))
            (when (fx>= bid 0)
              (emmu-slab-release! a bid)))
          1)))))

(define-algorithm-test-suite emmu-kv-tier-disk-store-spec-pbt-test
  "runtime/emmu-kv/tier-disk-store declarative PBT, complexity and benchmark suite"
  EmmuKvTierDiskStoreSpec.)

;; ============================================================================
;; Suite 2: Deterministic Adversarial Security, Custody & Contract Suite
;; ============================================================================

(def emmu-kv-tier-disk-store-adversarial-test
  (test-suite "runtime/emmu-kv/tier-disk-store adversarial safety, integrity and custody suite"

    (test-case "exact-once atomic destroy fence fails closed on all APIs"
      (let* ((dir (%mk-temp-dir "destroy"))
             (bpb 512)
             (tpb 4)
             (a (emmu-arena-create 8 bpb))
             (ds (emmu-disk-store-create dir (* 8 (+ 64 bpb)) bpb tpb 4 0 0))
             (seq (%fill-pattern-seq! a 2 5))
             (toks (%make-tokens 8 10))
             (keys (make-u8vector 64 0))
             (out (make-u32vector 1 99)))
        (unwind-protect
          (begin
            (check (emmu-disk-store-open? ds) => #t)
            (check (emmu-disk-store-put-seq-prefix! ds seq toks 8 "close|v1") => 2)
            (emmu-disk-store-destroy! ds)
            (emmu-disk-store-destroy! ds)
            (check (emmu-disk-store-open? ds) => #f)
            (check (emmu-disk-store-used-bytes ds) => 0)
            (check (emmu-disk-store-entry-count ds) => 0)
            (check (emmu-disk-store-derive-chain-keys! ds toks 8 "close|v1" keys 2) => 0)
            (check (emmu-disk-store-put-block-keyed! ds seq 0 keys 0) => -1)
            (check (emmu-disk-store-load-block-keyed! ds a keys 0) => -1)
            (check (emmu-disk-store-put-seq-prefix! ds seq toks 8 "close|v1") => 0)
            (check (emmu-disk-store-load-prefix! ds a 4 toks 8 "close|v1" out) => #f)
            (check (u32vector-ref out 0) => 0)
            (emmu-seq-release-all! seq)
            (check (emmu-arena-live-blocks a) => 0))
          (begin
            (emmu-arena-destroy! a)
            (%rm-rf! dir)))))

    (test-case "lstat symlink defense, reserved-word tamper, trailing bytes & SHA-256 tamper reject with -2 and zero HBM leak"
      (let* ((dir (%mk-temp-dir "tamper"))
             (bpb 512)
             (tpb 4)
             (a (emmu-arena-create 16 bpb))
             (ds (emmu-disk-store-create dir (* 16 (+ 64 bpb)) bpb tpb 4 0 0))
             (seq (%fill-pattern-seq! a 4 33))
             (toks (%make-tokens 16 300))
             (keys (make-u8vector (* 4 32) 0)))
        (unwind-protect
          (begin
            (check (emmu-disk-store-derive-chain-keys! ds toks 16 "tamper|v1" keys 4) => 4)
            (check (emmu-disk-store-put-seq-prefix! ds seq toks 16 "tamper|v1") => 4)
            (let* ((h0 (%bytes->hex64 keys 0))
                   (h1 (%bytes->hex64 keys 32))
                   (h2 (%bytes->hex64 keys 64))
                   (h3 (%bytes->hex64 keys 96))
                   (p0 (%shard-entry-path dir h0))
                   (p1 (%shard-entry-path dir h1))
                   (p2 (%shard-entry-path dir h2))
                   (p3 (%shard-entry-path dir h3)))
              ;; 0: Symlink attack -> rejected with -2 & corrupt-rejects++
              (delete-file p0)
              (create-symbolic-link "/etc/hosts" p0)
              (let ((cr0 (emmu-disk-store-corrupt-rejects ds)))
                (check (emmu-disk-store-load-block-keyed! ds a keys 0) => -2)
                (check (fx> (emmu-disk-store-corrupt-rejects ds) cr0) => #t))
              ;; 1: Reserved header word (byte 28) flip -> rejected with -2
              (let ((raw (call-with-input-file p1
                           (lambda (ip)
                             (let ((v (make-u8vector (+ 64 bpb) 0)))
                               (read-subu8vector v 0 (+ 64 bpb) ip)
                               v)))))
                (u8vector-set! raw 28 1)
                (call-with-output-file p1
                  (lambda (op) (write-subu8vector raw 0 (+ 64 bpb) op))))
              (check (emmu-disk-store-load-block-keyed! ds a keys 32) => -2)
              ;; 2: Trailing extra byte appended -> rejected with -2
              (let ((raw (call-with-input-file p2
                           (lambda (ip)
                             (let ((v (make-u8vector (+ 65 bpb) 0)))
                               (read-subu8vector v 0 (+ 64 bpb) ip)
                               v)))))
                (call-with-output-file p2
                  (lambda (op) (write-subu8vector raw 0 (+ 65 bpb) op))))
              (check (emmu-disk-store-load-block-keyed! ds a keys 64) => -2)
              ;; 3: Payload bit flip -> SHA-256 mismatch rejected with -2
              (let ((raw (call-with-input-file p3
                           (lambda (ip)
                             (let ((v (make-u8vector (+ 64 bpb) 0)))
                               (read-subu8vector v 0 (+ 64 bpb) ip)
                               v)))))
                (u8vector-set! raw (+ 64 10) (fxxor (u8vector-ref raw (+ 64 10)) 1))
                (call-with-output-file p3
                  (lambda (op) (write-subu8vector raw 0 (+ 64 bpb) op))))
              (check (emmu-disk-store-load-block-keyed! ds a keys 96) => -2)
              ;; Conservation holds after reconciling all 4 corruptions
              (check (%check-conservation! ds) => #t)
              (check (emmu-disk-store-used-bytes ds) => 0)
              ;; Healing put atomically replaces symlink without following it
              (check (emmu-disk-store-put-block-keyed! ds seq 0 keys 0) => 1)
              (let ((bid (emmu-disk-store-load-block-keyed! ds a keys 0)))
                (check (fx>= bid 0) => #t)
                (emmu-slab-release! a bid))
              (emmu-seq-release-all! seq)
              (check (emmu-arena-live-blocks a) => 0)))
          (begin
            (emmu-disk-store-destroy! ds)
            (emmu-arena-destroy! a)
            (%rm-rf! dir)))))

    (test-case "checked HBM read/write custody, geometry mismatch, stale tmp sweep & key/token bounds"
      (let* ((dir (%mk-temp-dir "custody"))
             (bpb 512)
             (tpb 4)
             (a-ok (emmu-arena-create 8 bpb))
             (a-bad-sz (emmu-arena-create 8 1024))
             (a-closed (emmu-arena-create 8 bpb))
             (ds (emmu-disk-store-create dir (* 8 (+ 64 bpb)) bpb tpb 4 0 0))
             (seq-bad (%fill-pattern-seq! a-bad-sz 1 1))
             (seq-closed (%fill-pattern-seq! a-closed 1 2))
             (key (make-u8vector 32 42))
             (short-key (make-u8vector 16 0)))
        (unwind-protect
          (begin
            ;; Destroy a-closed -> reading from it MUST fail closed and NOT poison disk!
            (emmu-arena-destroy! a-closed)
            (check (emmu-disk-store-put-block-keyed! ds seq-closed 0 key 0) => -1)
            (check (emmu-disk-store-entry-count ds) => 0)
            (check (emmu-disk-store-used-bytes ds) => 0)
            ;; Mismatched block-bytes arena fails closed on put & load
            (check (emmu-disk-store-put-block-keyed! ds seq-bad 0 key 0) => -1)
            (check (emmu-disk-store-load-block-keyed! ds a-bad-sz key 0) => -1)
            ;; Key-slice out-of-bounds fails closed without raising
            (check (emmu-disk-store-put-block-keyed! ds seq-bad 0 short-key 0) => -1)
            (check (emmu-disk-store-load-block-keyed! ds a-ok short-key 0) => -1)
            (check (emmu-disk-store-load-block-keyed! ds a-ok key -1) => -1)
            (check (emmu-disk-store-load-block-keyed! ds a-ok key 1) => -1)
            ;; Oversized n-toks clamped safely to actual token vector length
            (let ((out-k (make-u8vector 128 0))
                  (tiny-toks (u32vector 1 2 3 4)))
              (check (emmu-disk-store-derive-chain-keys! ds tiny-toks 100 "b|v1" out-k 4) => 1))
            ;; Plant stale .tmp files in root & shard dir -> startup sweep removes them all
            (create-directory* (string-append dir "/aa"))
            (call-with-output-file (string-append dir "/.tmp.999.1") (lambda (p) (write-u8 1 p)))
            (call-with-output-file (string-append dir "/aa/.tmp.999.2") (lambda (p) (write-u8 2 p)))
            (emmu-disk-store-destroy! ds)
            (let ((ds2 (emmu-disk-store-create dir (* 8 (+ 64 bpb)) bpb tpb 4 0 0)))
              (check (%count-tmp-files-recursive dir) => 0)
              (emmu-disk-store-destroy! ds2))
            (emmu-seq-release-all! seq-bad)
            (check (emmu-arena-live-blocks a-ok) => 0)
            (check (emmu-arena-live-blocks a-bad-sz) => 0))
          (begin
            (emmu-disk-store-destroy! ds)
            (emmu-arena-destroy! a-ok)
            (emmu-arena-destroy! a-bad-sz)
            (%rm-rf! dir)))))

    (test-case "tracked CLOS-MOP EmmuKvTierDiskStoreEngine. contract & regime dispatch"
      (check (engine-contract-admissible? EmmuKvTierDiskStoreEngine.
               '((max-bytes . 65536) (bytes-per-block . 4096) (tokens-per-block . 16)
                 (store-open? . #t) (lstat-nofollow? . #t)))
             => #t)
      (check (engine-contract-admissible? EmmuKvTierDiskStoreEngine.
               '((max-bytes . 2048) (bytes-per-block . 4096) (tokens-per-block . 16)
                 (store-open? . #t) (lstat-nofollow? . #t)))
             => #f)
      (check (engine-contract-admissible? EmmuKvTierDiskStoreEngine.
               '((max-bytes . 65536) (bytes-per-block . 4096) (tokens-per-block . 16)
                 (store-open? . #t) (lstat-nofollow? . #f)))
             => #f)
      (let ((caps (engine-capabilities EmmuKvTierDiskStoreEngine.))
            (spec-pb (engine-specialize EmmuKvTierDiskStoreEngine. EpistemicServingRegime.))
            (spec-cn (engine-specialize EmmuKvTierDiskStoreEngine. ColdNoveltyServingRegime.)))
        (check (not (not (memq 'lstat-symlink-and-reserved-word-firewall caps))) => #t)
        (check (not (not (memq 'exact-disk-byte-budget-conservation caps))) => #t)
        (check (cdr (assq 'parallel-fanout-io? spec-pb)) => #t)
        (check (cdr (assq 'lstat-nofollow? spec-cn)) => #t))
      (%cleanup-registered-tmp-dirs!))))
