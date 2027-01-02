;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Top-Level Yuanxu `Std.Algorithms` Engine: Alternating Dual-Superblock
;;; Zero-Copy Epistemic Slab PackStore (`std/algorithms/epistemic-slab-packstore.ss`).
;;;
;;; Formal Feature Name:        'epistemic-slab-packstore
;;; Formal Implementation Name: 'alternating-dual-superblock-provenance-slab-packstore
;;;
;;; Directly implements `docs/designs/emmu-zero-copy-persistence-recovery-architecture.org`
;;; and `dev/proofs/lean/EmmuZeroCopyPersistenceRecoverySafety.lean` (REQ-EZPR-1..5):
;;;   1. ASLR & Rebuild Safety: zero raw Gambit closure pointers persisted;
;;;      only canonical `(rule-id, guard-ir-digest)` words are written and
;;;      closures re-bind post-verification via caller resolver.
;;;   2. Alternating A/B Superblock Crash Consistency (`gen % 2`):
;;;      immutable `slab_<gen>.pack` -> `force-output` -> `rename-file` ->
;;;      `superblock_{a,b}.tmp` -> `force-output` -> atomic `rename-file`.
;;;      Zero in-place overwrites; SIGKILL at any micro-stage preserves `>= 1`
;;;      intact durable generation.
;;;   3. Closed Header + Payload Castagnoli CRC32C Bit-Rot Verification:
;;;      corrupted slot rejected atomically with fallback to opposite intact
;;;      slot or clean `gen = 0`.
;;;   4. 4-Tuple Epistemic Provenance Seal:
;;;      `(model-digest, grammar-digest, runtime-abi-digest, policy-epoch)`
;;;      gates cold-start hydration; any drift yields clean `gen = 0`.
;;;   5. Hydrate-Time Geometry & Fixnum Gate:
;;;      verifies `payload-offset % 128 == 0` AND every slab word `< 2^60`.
;;;   6. Anti-Rollback Monotonic Selection:
;;;      always restores `max(slot-a.gen, slot-b.gen)` across valid slots.
;;;   7. Global Monotonic Disk Epoch Counter:
;;;      allocates `next-disk-gen = max(slot-a.gen, slot-b.gen) + 1` (and
;;;      strictly skips any orphan staged pack), preventing collisions across
;;;      branch-switch provenance resets or bit-rot fallbacks.
;;;
;;; Architectural Properties:
;;;   - ZERO C/FFI imports, ZERO `c-ast`/`gpu-dsl` imports, ZERO upward runtime imports.

(import :std/sync/atomic
        (only-in :clan/poo/object .def)
        (only-in :tao3k/kontinuum/std/ops/hash-ops crc32c-subu8vector crc32c-u8vector)
        :tao3k/kontinuum/std/contracts/objects
        "epistemic-tlb-slab.ss"
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-file-info-size host-file-info-type host-storage-call-with-input-file host-storage-call-with-output-file host-storage-create-directory* host-storage-delete-file host-storage-file-exists? host-storage-file-info host-storage-path-expand host-storage-rename-file)
        (only-in :tao3k/kontinuum/std/contracts/host-os-port-capability host-process-current-pid)
        (only-in :tao3k/kontinuum/std/contracts/host-endpoints-and-paths-capability host-port-read-subu8vector! host-port-write-subu8vector!))

(export
  +slab-pack-header-bytes+
  +slab-pack-version+
  +superblock-slot-even+
  +superblock-slot-odd+
  (struct-out epistemic-provenance-seal)
  epistemic-provenance-seal-create
  epistemic-provenance-seal-equal?
  (struct-out slab-superblock-info)
  (struct-out slab-commit-result)
  (struct-out slab-hydrate-result)
  (struct-out slab-raw-hydrate-result)
  epistemic-slab-pack-path
  epistemic-slab-superblock-path
  epistemic-slab-validate-words-unboxed?
  epistemic-slab-store-read-superblock
  epistemic-slab-store-next-disk-gen
  epistemic-slab-store-commit-raw!
  epistemic-slab-store-commit!
  epistemic-slab-store-hydrate-raw-candidates
  epistemic-slab-store-hydrate-raw
  epistemic-slab-store-hydrate
  EpistemicSlabPackStore. epistemic-slab-packstore-fault-count reset-epistemic-slab-packstore-fault-count!)
(def *epistemic-slab-packstore-fault-count* (make-atomic-fxbox 0)) (def (epistemic-slab-packstore-fault-count) => :fixnum (atomic-fxbox-ref *epistemic-slab-packstore-fault-count* (memory-order acquire))) (def (reset-epistemic-slab-packstore-fault-count!) => :void (atomic-fxbox-set! *epistemic-slab-packstore-fault-count* 0 (memory-order release)) (void)) (def (%epistemic-slab-packstore-record-fault-false! _e) => :boolean (atomic-fxbox-fetch-add! *epistemic-slab-packstore-fault-count* 1 (memory-order relaxed)) #f)

;; 128-byte aligned binary header so `payload-offset == 128` (`128 % 128 == 0`).
(def +slab-pack-header-bytes+ 128)
(def +slab-pack-version+      1)
(def +superblock-slot-even+   0) ;; superblock_a.bin (gen % 2 == 0)
(def +superblock-slot-odd+    1) ;; superblock_b.bin (gen % 2 == 1)

;; 8-byte ASCII magic headers: "KESLABPK" and "KESBSLOT".
(def +pack-magic+ (u8vector 75 69 83 76 65 66 80 75))
(def +sblk-magic+ (u8vector 75 69 83 66 83 76 79 84))

;; ============================================================================
;; 1. Data Structures (Zero ASCII digits in struct or slot names)
;; ============================================================================

(defstruct epistemic-provenance-seal
  ((model-digest       : :fixnum)
   (grammar-digest     : :fixnum)
   (runtime-abi-digest : :fixnum)
   (policy-epoch       : :fixnum))
  transparent: #t
  final: #t)

(def (epistemic-provenance-seal-create model-digest grammar-digest
                                       runtime-abi-digest policy-epoch)
  (make-epistemic-provenance-seal
    (mask-sixty-bit model-digest)
    (mask-sixty-bit grammar-digest)
    (mask-sixty-bit runtime-abi-digest)
    (mask-sixty-bit policy-epoch)))

(def (epistemic-provenance-seal-equal? (a : epistemic-provenance-seal)
                                       (b : epistemic-provenance-seal)) => :boolean
  (and (fx= (epistemic-provenance-seal-model-digest a)
            (epistemic-provenance-seal-model-digest b))
       (fx= (epistemic-provenance-seal-grammar-digest a)
            (epistemic-provenance-seal-grammar-digest b))
       (fx= (epistemic-provenance-seal-runtime-abi-digest a)
            (epistemic-provenance-seal-runtime-abi-digest b))
       (fx= (epistemic-provenance-seal-policy-epoch a)
            (epistemic-provenance-seal-policy-epoch b))))

(defstruct slab-superblock-info
  ((valid?          : :boolean)
   (generation      : :fixnum)
   (slot-parity     : :fixnum)
   (capacity-slots  : :fixnum)
   (payload-offset  : :fixnum)
   (seal            : :t)
   (pack-payload-crc : :fixnum)
   (corrupted?      : :boolean))
  transparent: #t
  final: #t)

(defstruct slab-commit-result
  ((committed?      : :boolean)
   (generation      : :fixnum)
   (slot-parity     : :fixnum)
   (pack-path       : :string)
   (superblock-path : :string)
   (payload-crc     : :fixnum)
   (stage-halted    : :symbol))
  transparent: #t
  final: #t)

(defstruct slab-hydrate-result
  ((slab              : epistemic-tlb-slab)
   (active-gen        : :fixnum)
   (slab-ready?       : :boolean)
   (restored?         : :boolean)
   (fallback-used?    : :boolean)
   (stale-seal-count  : :fixnum)
   (corrupted-count   : :fixnum)
   (rebound-closures  : :fixnum)
   (sentinel-closures : :fixnum))
  transparent: #t
  final: #t)

(defstruct slab-raw-hydrate-result
  ((words               : :t)
   (capacity-slots      : :fixnum)
   (generation          : :fixnum)
   (slab-ready?         : :boolean)
   (hydrated-from-disk? : :boolean)
   (fallback-used?      : :boolean)
   (rejected-stale      : :fixnum)
   (rejected-corrupt    : :fixnum))
  transparent: #t
  final: #t)

;; ============================================================================
;; 2. Pure-Scheme Little-Endian Encoding & Crash-Atomic File Staging
;; ============================================================================

(def (%put-u32-le! (buf : :u8vector) (off : :fixnum) (v : :fixnum))
  (##u8vector-set! buf off         (##fxand v #xFF))
  (##u8vector-set! buf (fx+ off 1) (##fxand (##fxarithmetic-shift-right v 8) #xFF))
  (##u8vector-set! buf (fx+ off 2) (##fxand (##fxarithmetic-shift-right v 16) #xFF))
  (##u8vector-set! buf (fx+ off 3) (##fxand (##fxarithmetic-shift-right v 24) #xFF)))

(def (%get-u32-le (buf : :u8vector) (off : :fixnum)) => :fixnum
  (##fxior (##u8vector-ref buf off)
           (##fxarithmetic-shift-left (##u8vector-ref buf (fx+ off 1)) 8)
           (##fxarithmetic-shift-left (##u8vector-ref buf (fx+ off 2)) 16)
           (##fxarithmetic-shift-left (##u8vector-ref buf (fx+ off 3)) 24)))

(def (%put-u64-le! (buf : :u8vector) (off : :fixnum) v)
  (%put-u32-le! buf off (bitwise-and v #xFFFFFFFF))
  (%put-u32-le! buf (fx+ off 4) (bitwise-and (arithmetic-shift v -32) #xFFFFFFFF)))

(def (%get-u64-le (buf : :u8vector) (off : :fixnum))
  (bitwise-ior (%get-u32-le buf off)
               (arithmetic-shift (%get-u32-le buf (fx+ off 4)) 32)))

(def (%magic-eq? (buf : :u8vector) (magic : :u8vector)) => :boolean
  (and (fx>= (##u8vector-length buf) 8)
       (let lp ((i 0))
         (cond
           ((fx>= i 8) #t)
           ((fx= (##u8vector-ref buf i) (##u8vector-ref magic i)) (lp (fx+ i 1)))
           (else #f)))))

(def +slab-packstore-max-file-bytes+ 67108864) ;; 64 MiB fail-closed read cap

(def (%slab-lstat-info (path : :string))
  (with-catch %epistemic-slab-packstore-record-fault-false! (lambda () (host-storage-file-info path #f))))

(def (%read-file-u8 (path : :string))
  (let ((info (%slab-lstat-info path)))
    (if (not (and info
                  (eq? (host-file-info-type info) 'regular)
                  (>= (host-file-info-size info) 0)
                  (<= (host-file-info-size info) +slab-packstore-max-file-bytes+)))
      #f
      (with-catch
        %epistemic-slab-packstore-record-fault-false!
        (lambda ()
          (let* ((sz  (host-file-info-size info))
                 (buf (make-u8vector sz 0)))
            (host-storage-call-with-input-file path
              (lambda (p)
                (let ((n (host-port-read-subu8vector! buf 0 sz p)))
                  (and (fx= n sz) buf))))))))))

(def *slab-tmp-seq* (make-atomic-fxbox 0))

(def (%next-tmp-path (base : :string) (tag : :string)) => :string
  (let ((n (fx+ 1 (atomic-fxbox+/fetch! *slab-tmp-seq* 1 (memory-order acquire-release)))))
    (string-append base "." tag "." (number->string (host-process-current-pid)) "." (number->string n) ".tmp")))

(def (%write-tmp-u8s! (tmp-path : :string) (chunks : :list)) => :boolean
  (with-catch
    (lambda (_)
      (with-catch %epistemic-slab-packstore-record-fault-false!
        (lambda () (when (host-storage-file-exists? tmp-path) (host-storage-delete-file tmp-path))))
      #f)
    (lambda ()
      (host-storage-call-with-output-file tmp-path
        (lambda (p)
          (for-each (lambda (c) (host-port-write-subu8vector! c 0 (##u8vector-length c) p)) chunks)
          (force-output p)))
      #t)))

(def (%write-atomic-u8s! (path : :string) (tag : :string) (chunks : :list)) => :boolean
  (let ((existing (%slab-lstat-info path)))
    (if (and existing (not (eq? (host-file-info-type existing) 'regular)))
      #f
      (let ((tmp (%next-tmp-path path tag)))
        (and (%write-tmp-u8s! tmp chunks)
             (with-catch
               (lambda (_)
                 (with-catch %epistemic-slab-packstore-record-fault-false!
                   (lambda () (when (host-storage-file-exists? tmp) (host-storage-delete-file tmp))))
                 #f)
               (lambda ()
                 (host-storage-rename-file tmp path)
                 #t)))))))

(def (epistemic-slab-pack-path (store-dir : :string) (gen : :fixnum)) => :string
  (host-storage-path-expand (string-append "slab_" (number->string gen) ".pack") store-dir))

(def (epistemic-slab-superblock-path (store-dir : :string) (slot-parity : :fixnum)) => :string
  (host-storage-path-expand (if (fx= (fxand slot-parity 1) +superblock-slot-even+)
                 "superblock_a.bin"
                 "superblock_b.bin")
               store-dir))

;; Validate that every payload word in `slab` lies strictly below `2^60`.
(def (epistemic-slab-validate-words-unboxed? (slab : epistemic-tlb-slab)) => :boolean
  (let* ((cap   (epistemic-tlb-slab-capacity-slots slab))
         (pad   (epistemic-tlb-slab-pad-words slab))
         (words (epistemic-tlb-slab-words slab))
         (n-w   (fx* cap +words-per-cell+)))
    (let lp ((i 0))
      (cond
        ((fx>= i n-w) #t)
        ((unboxed-fixnum-word? (##u64vector-ref words (fx+ pad i)))
         (lp (fx+ i 1)))
        (else #f)))))

;; ============================================================================
;; 3. Superblock Read, Monotonic Disk Epoch & Crash-Atomic Dual-Slot Commit
;; ============================================================================

(def (%encode-superblock (gen : :fixnum) (slot-parity : :fixnum)
                         (cap : :fixnum) (payload-off : :fixnum)
                         (seal : epistemic-provenance-seal)
                         (payload-crc : :fixnum)) => :u8vector
  (let ((buf (make-u8vector +slab-pack-header-bytes+ 0)))
    (subu8vector-move! +sblk-magic+ 0 8 buf 0)
    (%put-u64-le! buf 8  +slab-pack-version+)
    (%put-u64-le! buf 16 gen)
    (%put-u64-le! buf 24 (fxand slot-parity 1))
    (%put-u64-le! buf 32 cap)
    (%put-u64-le! buf 40 payload-off)
    (%put-u64-le! buf 48 (epistemic-provenance-seal-model-digest seal))
    (%put-u64-le! buf 56 (epistemic-provenance-seal-grammar-digest seal))
    (%put-u64-le! buf 64 (epistemic-provenance-seal-runtime-abi-digest seal))
    (%put-u64-le! buf 72 (epistemic-provenance-seal-policy-epoch seal))
    (%put-u64-le! buf 80 payload-crc)
    ;; Compute Castagnoli CRC32C over bytes 0..119; store in final 8 bytes (120..127)
    ;; so bit-rot at ANY byte in [0..127] is 100% detected.
    (%put-u64-le! buf 120 (crc32c-subu8vector buf 0 120))
    buf))

(def (epistemic-slab-store-read-superblock (store-dir : :string)
                                           (slot-parity : :fixnum))
  (let* ((parity (fxand slot-parity 1))
         (path   (epistemic-slab-superblock-path store-dir parity))
         (buf    (%read-file-u8 path)))
    (if (not buf)
      (make-slab-superblock-info #f 0 parity 0 0 #f 0 #f)
      (if (or (not (fx= (##u8vector-length buf) +slab-pack-header-bytes+))
              (not (%magic-eq? buf +sblk-magic+)))
        (make-slab-superblock-info #f 0 parity 0 0 #f 0 #t)
        (let* ((stored-crc (%get-u64-le buf 120))
               (calc-crc   (crc32c-subu8vector buf 0 120))
               (ver        (%get-u64-le buf 8))
               (gen        (%get-u64-le buf 16))
               (f-parity   (%get-u64-le buf 24))
               (cap        (%get-u64-le buf 32))
               (pay-off    (%get-u64-le buf 40))
               (m-dig      (%get-u64-le buf 48))
               (g-dig      (%get-u64-le buf 56))
               (a-dig      (%get-u64-le buf 64))
               (p-ep       (%get-u64-le buf 72))
               (pay-crc    (%get-u64-le buf 80)))
          (if (or (not (= stored-crc calc-crc))
                  (not (= ver +slab-pack-version+))
                  (not (unboxed-fixnum-word? gen))
                  (fx<= gen 0)
                  (not (= f-parity parity))
                  (not (fx= (fxand gen 1) parity))
                  (not (unboxed-fixnum-word? cap))
                  (fx< cap 4)
                  (not (fx= (fxand cap (fx- cap 1)) 0))
                  (not (unboxed-fixnum-word? pay-off))
                  (not (fx= (fxand pay-off (fx- +cacheline-bytes+ 1)) 0))
                  (not (unboxed-fixnum-word? m-dig))
                  (not (unboxed-fixnum-word? g-dig))
                  (not (unboxed-fixnum-word? a-dig))
                  (not (unboxed-fixnum-word? p-ep))
                  (not (unboxed-fixnum-word? pay-crc)))
            (make-slab-superblock-info #f 0 parity 0 0 #f 0 #t)
            (make-slab-superblock-info
              #t gen parity cap pay-off
              (make-epistemic-provenance-seal m-dig g-dig a-dig p-ep)
              pay-crc #f)))))))

;; Global Monotonic Disk Epoch Counter (`REQ-EZPR-5`):
;; `next-disk-gen = max(slot-a.gen, slot-b.gen) + 1`, advancing past any
;; unreferenced orphan `slab_<n>.pack` left behind by a prior mid-staging crash.
(def (epistemic-slab-store-next-disk-gen (store-dir : :string)) => :fixnum
  (let* ((sa (epistemic-slab-store-read-superblock store-dir +superblock-slot-even+))
         (sb (epistemic-slab-store-read-superblock store-dir +superblock-slot-odd+))
         (ga (if (slab-superblock-info-valid? sa) (slab-superblock-info-generation sa) 0))
         (gb (if (slab-superblock-info-valid? sb) (slab-superblock-info-generation sb) 0))
         (base (fx+ (fxmax ga gb) 1)))
    (let lp ((g base))
      (if (host-storage-file-exists? (epistemic-slab-pack-path store-dir g))
        (lp (fx+ g 1))
        g))))

(def (%serialize-raw-words (cap : :fixnum) (words : :u64vector) (pad : :fixnum))
  (let* ((n-w (fx* cap +words-per-cell+))
         (len (##u64vector-length words)))
    (if (or (fx<= cap 0) (fx< pad 0) (fx> (fx+ pad n-w) len))
      #f
      (let ((buf (make-u8vector (fx* n-w 8) 0)))
        (let lp ((i 0))
          (if (fx>= i n-w)
            buf
            (let ((w (##u64vector-ref words (fx+ pad i))))
              (if (not (unboxed-fixnum-word? w))
                #f
                (begin
                  (%put-u64-le! buf (fx* i 8) w)
                  (lp (fx+ i 1)))))))))))

(def (%serialize-slab-payload (slab : epistemic-tlb-slab))
  (%serialize-raw-words
    (epistemic-tlb-slab-capacity-slots slab)
    (epistemic-tlb-slab-words slab)
    (epistemic-tlb-slab-pad-words slab)))

(def (%encode-pack-header (gen : :fixnum) (cap : :fixnum)
                          (seal : epistemic-provenance-seal)
                          (payload-crc : :fixnum)) => :u8vector
  (let ((hdr (make-u8vector +slab-pack-header-bytes+ 0)))
    (subu8vector-move! +pack-magic+ 0 8 hdr 0)
    (%put-u64-le! hdr 8  +slab-pack-version+)
    (%put-u64-le! hdr 16 gen)
    (%put-u64-le! hdr 24 cap)
    (%put-u64-le! hdr 32 +slab-pack-header-bytes+)
    (%put-u64-le! hdr 40 (fx* cap +words-per-cell+))
    (%put-u64-le! hdr 48 (epistemic-provenance-seal-model-digest seal))
    (%put-u64-le! hdr 56 (epistemic-provenance-seal-grammar-digest seal))
    (%put-u64-le! hdr 64 (epistemic-provenance-seal-runtime-abi-digest seal))
    (%put-u64-le! hdr 72 (epistemic-provenance-seal-policy-epoch seal))
    (%put-u64-le! hdr 80 payload-crc)
    ;; Header CRC over bytes 0..119 stored at final 8 bytes (120..127) for 100% header coverage.
    (%put-u64-le! hdr 120 (crc32c-subu8vector hdr 0 120))
    hdr))

;; Crash-atomic alternating dual-superblock commit (`REQ-EZPR-1`, `REQ-EZPR-5`).
;; Optional `simulate-crash-stage`:
;;   'none               -> full durable commit
;;   'after-pack         -> simulates SIGKILL after writing `slab_<gen>.pack` before manifest
;;   'after-manifest-tmp -> simulates SIGKILL after staging `superblock.tmp` before atomic rename
(def (epistemic-slab-store-commit-raw! (store-dir : :string)
                                       (cap : :fixnum)
                                       (words : :u64vector)
                                       (pad : :fixnum)
                                       (seal : epistemic-provenance-seal)
                                       (simulate-crash-stage 'none)
                                       (explicit-gen #f))
  (host-storage-create-directory* store-dir)
  (let ((payload (%serialize-raw-words cap words pad)))
    (if (not payload)
      (make-slab-commit-result #f 0 0 "" "" 0 'invalid-word)
      (let* ((min-gen    (epistemic-slab-store-next-disk-gen store-dir))
             (gen        (if (and (fixnum? explicit-gen) (fx>= explicit-gen min-gen))
                           explicit-gen
                           min-gen))
             (parity     (fxand gen 1))
             (pay-crc    (crc32c-u8vector payload))
             (pack-hdr   (%encode-pack-header gen cap seal pay-crc))
             (pack-path  (epistemic-slab-pack-path store-dir gen))
             (sblk-path  (epistemic-slab-superblock-path store-dir parity))
             (sblk-bytes (%encode-superblock gen parity cap +slab-pack-header-bytes+ seal pay-crc)))
        ;; Stage 1: write-once immutable `slab_<gen>.pack` via tmp + flush + rename.
        (if (or (host-storage-file-exists? pack-path)
                (not (%write-atomic-u8s! pack-path "pack" (list pack-hdr payload))))
          (make-slab-commit-result #f gen parity pack-path sblk-path pay-crc 'pack-write-failed)
          (cond
            ((eq? simulate-crash-stage 'after-pack)
             (make-slab-commit-result #f gen parity pack-path sblk-path pay-crc 'after-pack))
            ((eq? simulate-crash-stage 'after-manifest-tmp)
             (let ((tmp (%next-tmp-path sblk-path "sblk")))
               (%write-tmp-u8s! tmp (list sblk-bytes))
               (make-slab-commit-result #f gen parity pack-path sblk-path pay-crc 'after-manifest-tmp)))
            (else
             ;; Stage 2: alternating superblock (`gen % 2`) tmp + flush + atomic rename.
             (let ((ok (%write-atomic-u8s! sblk-path "sblk" (list sblk-bytes))))
               (make-slab-commit-result ok gen parity pack-path sblk-path pay-crc
                                        (if ok 'committed 'superblock-rename-failed))))))))))

(def (epistemic-slab-store-commit! (store-dir : :string)
                                   (slab : epistemic-tlb-slab)
                                   (seal : epistemic-provenance-seal)
                                   (simulate-crash-stage 'none))
  (epistemic-slab-store-commit-raw!
    store-dir
    (epistemic-tlb-slab-capacity-slots slab)
    (epistemic-tlb-slab-words slab)
    (epistemic-tlb-slab-pad-words slab)
    seal
    simulate-crash-stage))

;; ============================================================================
;; 4. Cold-Start Verification, Anti-Rollback Selection & Canonical Re-Binding
;; ============================================================================

;; Verify pack file CRC, 128B payload alignment, provenance seal, and 60-bit lane bound.
;; Returns `(values #t buf)` on full verification, or `(values #f #f)` on any corruption.
(def (%verify-and-read-pack (store-dir : :string)
                            (sb : slab-superblock-info)
                            (live-seal : epistemic-provenance-seal))
  (let* ((gen  (slab-superblock-info-generation sb))
         (cap  (slab-superblock-info-capacity-slots sb))
         (path (epistemic-slab-pack-path store-dir gen))
         (buf  (%read-file-u8 path)))
    (if (or (not buf)
            (fx< (##u8vector-length buf) +slab-pack-header-bytes+)
            (not (%magic-eq? buf +pack-magic+)))
      (values #f #f)
      (let* ((ver         (%get-u64-le buf 8))
             (p-gen       (%get-u64-le buf 16))
             (p-cap       (%get-u64-le buf 24))
             (pay-off     (%get-u64-le buf 32))
             (pay-words   (%get-u64-le buf 40))
             (m-dig       (%get-u64-le buf 48))
             (g-dig       (%get-u64-le buf 56))
             (a-dig       (%get-u64-le buf 64))
             (p-ep        (%get-u64-le buf 72))
             (pay-crc     (%get-u64-le buf 80))
             (hdr-crc     (%get-u64-le buf 120))
             (calc-hdr    (crc32c-subu8vector buf 0 120))
             (exp-words   (fx* cap +words-per-cell+))
             (exp-bytes   (fx+ pay-off (fx* exp-words 8))))
        (if (or (not (= hdr-crc calc-hdr))
                (not (= ver +slab-pack-version+))
                (not (= p-gen gen))
                (not (= p-cap cap))
                (not (= pay-off (slab-superblock-info-payload-offset sb)))
                (not (fx= (fxand pay-off (fx- +cacheline-bytes+ 1)) 0))
                (not (= pay-words exp-words))
                (not (fx= (##u8vector-length buf) exp-bytes))
                (not (= pay-crc (slab-superblock-info-pack-payload-crc sb)))
                (not (epistemic-provenance-seal-equal?
                       (make-epistemic-provenance-seal m-dig g-dig a-dig p-ep)
                       live-seal))
                (not (= pay-crc (crc32c-subu8vector buf pay-off exp-bytes))))
          (values #f #f)
          ;; Enforce 60-bit unboxed fixnum invariant on every single word BEFORE hydration.
          (let lp ((i 0))
            (if (fx>= i exp-words)
              (values #t buf)
              (let ((w (%get-u64-le buf (fx+ pay-off (fx* i 8)))))
                (if (unboxed-fixnum-word? w)
                  (lp (fx+ i 1))
                  (values #f #f))))))))))

;; Bulk-copy verified words into a fresh singleton immortal `still` `u64vector` slab
;; and re-bind closures exclusively through canonical `(rule-id, guard-ir-digest)`.
(def (%hydrate-slab-from-pack (cap : :fixnum)
                              (pay-off : :fixnum)
                              (pack-buf : :u8vector)
                              (resolve-morphism : :t)
                              (simulated-base-words : :fixnum))
  (let* ((slab    (epistemic-tlb-slab-create cap simulated-base-words))
         (pad     (epistemic-tlb-slab-pad-words slab))
         (words   (epistemic-tlb-slab-words slab))
         (disp    (epistemic-tlb-slab-dispatch-table slab))
         (n-words (fx* cap +words-per-cell+)))
    (let lp-w ((i 0))
      (when (fx< i n-words)
        (##u64vector-set! words (fx+ pad i) (%get-u64-le pack-buf (fx+ pay-off (fx* i 8))))
        (lp-w (fx+ i 1))))
    ;; Canonical closure re-binding (`REQ-EZPR-2`): zero persisted code pointers!
    (let lp-s ((slot 0) (prob 0) (grad 0) (rebound 0) (sentinels 0))
      (if (fx>= slot cap)
        (begin
          (epistemic-tlb-slab-probation-cnt-set! slab prob)
          (epistemic-tlb-slab-graduated-cnt-set! slab grad)
          (values slab rebound sentinels))
        (let* ((base    (epistemic-tlb-cell-base slab slot))
               (st      (##u64vector-ref words (fx+ base +cell-off-state+)))
               (rule-id (##u64vector-ref words (fx+ base +cell-off-rule-id+)))
               (guard   (##u64vector-ref words (fx+ base +cell-off-guard-ir+))))
          (cond
            ((or (fx= st +tlb-state-probation+) (fx= st +tlb-state-graduated+))
             (let* ((fn  (and (procedure? resolve-morphism)
                              (resolve-morphism rule-id guard)))
                    (ok? (procedure? fn)))
               (vector-set! disp slot (if ok? fn %emmu-deopt-sentinel))
               (lp-s (fx+ slot 1)
                     (if (fx= st +tlb-state-probation+) (fx+ prob 1) prob)
                     (if (fx= st +tlb-state-graduated+) (fx+ grad 1) grad)
                     (if ok? (fx+ rebound 1) rebound)
                     (if ok? sentinels (fx+ sentinels 1)))))
            (else
             (vector-set! disp slot %emmu-deopt-sentinel)
             (lp-s (fx+ slot 1) prob grad rebound sentinels))))))))

;; Cold-start hydration with alternating A/B anti-rollback & bit-rot fallback (`REQ-EZPR-2..4`).
(def (epistemic-slab-store-hydrate (store-dir : :string)
                                   (live-seal : epistemic-provenance-seal)
                                   (default-slots : :fixnum)
                                   (resolve-morphism #f)
                                   (simulated-base-words 1))
  (let* ((sa (epistemic-slab-store-read-superblock store-dir +superblock-slot-even+))
         (sb (epistemic-slab-store-read-superblock store-dir +superblock-slot-odd+))
         (candidates (list sa sb)))
    ;; Sort candidates descending by generation so anti-rollback tries max(A, B) first.
    (let* ((ordered (if (and (slab-superblock-info-valid? sb)
                             (or (not (slab-superblock-info-valid? sa))
                                 (fx> (slab-superblock-info-generation sb)
                                      (slab-superblock-info-generation sa))))
                      (list sb sa)
                      (list sa sb)))
           (init-corrupt (fx+ (if (slab-superblock-info-corrupted? sa) 1 0)
                              (if (slab-superblock-info-corrupted? sb) 1 0))))
      (let lp ((rest ordered)
               (stale-cnt 0)
               (corrupt-cnt init-corrupt)
               (attempted-any? #f))
        (if (null? rest)
          ;; Clean gen = 0 boot: zero corrupted or stale data admitted.
          (make-slab-hydrate-result
            (epistemic-tlb-slab-create default-slots simulated-base-words)
            0 #t #f (or (fx> stale-cnt 0) (fx> corrupt-cnt 0))
            stale-cnt corrupt-cnt 0 0)
          (let ((cand (car rest)))
            (if (not (slab-superblock-info-valid? cand))
              (lp (cdr rest) stale-cnt corrupt-cnt (or attempted-any? (slab-superblock-info-corrupted? cand)))
              (if (not (epistemic-provenance-seal-equal?
                         (slab-superblock-info-seal cand) live-seal))
                (lp (cdr rest) (fx+ stale-cnt 1) corrupt-cnt #t)
                (let-values (((ok? pack-buf) (%verify-and-read-pack store-dir cand live-seal)))
                  (if (not ok?)
                    (lp (cdr rest) stale-cnt (fx+ corrupt-cnt 1) #t)
                    (let-values (((slab rebound sentinels)
                                  (%hydrate-slab-from-pack
                                    (slab-superblock-info-capacity-slots cand)
                                    (slab-superblock-info-payload-offset cand)
                                    pack-buf
                                    resolve-morphism
                                    simulated-base-words)))
                      (make-slab-hydrate-result
                        slab
                        (slab-superblock-info-generation cand)
                        #t #t (or attempted-any? (fx> corrupt-cnt 0) (fx> stale-cnt 0))
                        stale-cnt corrupt-cnt rebound sentinels))))))))))))

;; Enumerate ALL verified A/B raw-slab generations in strict descending generation order
;; (`max(A, B)` first, then intact alternate `min(A, B)`) so layered packstores with
;; external sidecars (`EpistemicDecisionPackStore.`) can fall back to the intact older
;; A/B generation if the newest generation's sidecar is bit-rotted or truncated (`REQ-SCAP-2`).
;; Returns `(values verified-candidates rejected-stale rejected-corrupt)`.
(def (epistemic-slab-store-hydrate-raw-candidates (store-dir : :string)
                                                  (live-seal : epistemic-provenance-seal))
  (let* ((sa (epistemic-slab-store-read-superblock store-dir +superblock-slot-even+))
         (sb (epistemic-slab-store-read-superblock store-dir +superblock-slot-odd+))
         (ordered (if (and (slab-superblock-info-valid? sb)
                           (or (not (slab-superblock-info-valid? sa))
                               (fx> (slab-superblock-info-generation sb)
                                    (slab-superblock-info-generation sa))))
                    (list sb sa)
                    (list sa sb)))
         (init-corrupt (fx+ (if (slab-superblock-info-corrupted? sa) 1 0)
                            (if (slab-superblock-info-corrupted? sb) 1 0))))
    (let lp ((rest ordered)
             (stale-cnt 0)
             (corrupt-cnt init-corrupt)
             (attempted-any? #f)
             (acc '()))
      (if (null? rest)
        (values (reverse acc) stale-cnt corrupt-cnt)
        (let ((cand (car rest)))
          (if (not (slab-superblock-info-valid? cand))
            (lp (cdr rest) stale-cnt corrupt-cnt
                (or attempted-any? (slab-superblock-info-corrupted? cand)) acc)
            (if (not (epistemic-provenance-seal-equal?
                       (slab-superblock-info-seal cand) live-seal))
              (lp (cdr rest) (fx+ stale-cnt 1) corrupt-cnt #t acc)
              (let-values (((ok? pack-buf) (%verify-and-read-pack store-dir cand live-seal)))
                (if (not ok?)
                  (lp (cdr rest) stale-cnt (fx+ corrupt-cnt 1) #t acc)
                  (let* ((cap     (slab-superblock-info-capacity-slots cand))
                         (pay-off (slab-superblock-info-payload-offset cand))
                         (n-w     (fx* cap +words-per-cell+))
                         (out-w   (make-u64vector n-w 0)))
                    (let lp-w ((i 0))
                      (when (fx< i n-w)
                        (##u64vector-set! out-w i (%get-u64-le pack-buf (fx+ pay-off (fx* i 8))))
                        (lp-w (fx+ i 1))))
                    (lp (cdr rest) stale-cnt corrupt-cnt #t
                        (cons (make-slab-raw-hydrate-result
                                out-w cap (slab-superblock-info-generation cand)
                                #t #t (or attempted-any? (fx> corrupt-cnt 0) (fx> stale-cnt 0))
                                stale-cnt corrupt-cnt)
                              acc))))))))))))

;; Raw-slab cold-start hydration returning the highest verified unboxed `u64vector` words (`cap * 16`)
;; so any 128B still-slab runtime (e.g. `gambit-emmu-slab`) shares the exact A/B verifier.
(def (epistemic-slab-store-hydrate-raw (store-dir : :string)
                                       (live-seal : epistemic-provenance-seal)
                                       (default-slots : :fixnum))
  (let-values (((cands stale-cnt corrupt-cnt)
                (epistemic-slab-store-hydrate-raw-candidates store-dir live-seal)))
    (if (null? cands)
      (make-slab-raw-hydrate-result
        #f default-slots 0 #t #f
        (or (fx> stale-cnt 0) (fx> corrupt-cnt 0))
        stale-cnt corrupt-cnt)
      (car cands))))

;; ============================================================================
;; 5. POO Algorithm Engine Prototype (`Std.Algorithms` Engine #24)
;; ============================================================================

(.def (EpistemicSlabPackStore. @ AlgorithmEngineBase.)
  feature-name: 'epistemic-slab-packstore
  implementation-name: 'alternating-dual-superblock-provenance-slab-packstore
  zero-ulp-exact?: #t
  make-seal: epistemic-provenance-seal-create
  seal-equal?: epistemic-provenance-seal-equal?
  validate-words-unboxed?: epistemic-slab-validate-words-unboxed?
  read-superblock: epistemic-slab-store-read-superblock
  next-disk-gen: epistemic-slab-store-next-disk-gen
  commit-raw!: epistemic-slab-store-commit-raw!
  hydrate-raw-candidates: epistemic-slab-store-hydrate-raw-candidates
  hydrate-raw: epistemic-slab-store-hydrate-raw
  commit!: epistemic-slab-store-commit!
  hydrate: epistemic-slab-store-hydrate)
