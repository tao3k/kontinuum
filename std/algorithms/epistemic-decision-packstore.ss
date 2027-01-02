;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Ceiling XXXV -> XXXVIII (Wave-20) Top-Level Yuanxu `Std.Algorithms` Engine:
;;; Seqlock-Consistent Alternating A/B CRC32C Provenance-Gated Decision-Collapse
;;; PackStore (`std/algorithms/epistemic-decision-packstore.ss`).
;;;
;;; Formal anchors:
;;;   - Lean 4: `dev/proofs/lean/SeqlockConsistentAbPackstoreAndAtomicHydrateSafety.lean`,
;;;             `dev/proofs/lean/UnifiedDecisionEscalationAndDurablePackstoreSafety.lean`
;;;   - Quint:  `dev/proofs/quint/seqlock_consistent_ab_packstore_atomic_hydrate_spec.qnt`
;;;   - SysML:  `dev/sysml/compiler/structural-context/seqlock-consistent-ab-packstore-and-atomic-hydrate.sysml`
;;;             (`REQ-SCAP-1..5`, `REQ-UDEP-3`)
;;;
;;; Wave-20 Closures (Defects M37a-M37e):
;;;   - M37a: Per-slot SRFI-230 atomic seqlock (`s1` even, `s1 == s2 == s3`) +
;;;           post-snapshot epoch/policy/dirty fence in `decision-packstore-slab->words`.
;;;   - M37b: Dual-generation A/B fallback (`epistemic-slab-store-hydrate-raw-candidates`)
;;;           recovering intact alternate generation on newest sidecar bit-rot.
;;;   - M37c: Write-locked monotonic `epistemic-decision-collapse-hydrate-slots-atomic!`
;;;           preserving 52-bit `bit-epochs` and live `dirty-mask` (`0` zombies).
;;;   - M37d: Per-directory serialized paired-generation commits, PID+atomic-nonce
;;;           temp files with `unwind-protect` cleanup, `pbp <= 10000` / `win >= 0`
;;;           bounds, and `Std.Ops` `u8-put-u32-le!`/`u8-ref-u32-le` convergence.
;;;   - M37e: ADR-0203 `defmethod/tracked` CLOS-MOP specialization & Zero-`Any` contract.

(declare (not safe) (block))

(import :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate with-completion-fifo-gate)
        (only-in :clan/poo/object .cc .def .mix .o)
        (only-in :clan/poo/mop .defmethod)
        (only-in :clan/poo/type define-type Type. Record Function. Symbol String Bool List Object Exactly element?)
        (only-in :clan/poo/number Integer)
        (only-in :tao3k/kontinuum/std/ops/hash-ops crc32c-subu8vector)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops u8-put-u32-le! u8-ref-u32-le)
        :tao3k/kontinuum/std/contracts/types
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/protocols/objects
        "epistemic-tlb-slab.ss"
        "epistemic-slab-packstore.ss"
        "epistemic-decision-collapse.ss"
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-file-info-size host-file-info-type host-storage-create-directory* host-storage-delete-file host-storage-file-exists? host-storage-file-info host-storage-open-input-file host-storage-open-output-file host-storage-path-normalize host-storage-rename-file)
        (only-in :tao3k/kontinuum/std/contracts/host-os-port-capability host-process-current-pid)
        (only-in :tao3k/kontinuum/std/contracts/host-endpoints-and-paths-capability host-port-close-input! host-port-close-output! host-port-read-subu8vector! host-port-write-subu8vector!))

(export
  +EDC-PACKSTORE-ABI-DIGEST+
  (struct-out decision-packstore-commit-receipt)
  (struct-out decision-packstore-hydrate-receipt)
  decision-packstore-texts-path
  decision-packstore-make-seal
  decision-packstore-slab->words
  decision-packstore-commit!
  decision-packstore-hydrate!
  EpistemicDecisionPackStoreContract
  derive-epistemic-decision-packstore
  EpistemicDecisionPackStore. epistemic-decision-packstore-fault-count reset-epistemic-decision-packstore-fault-count!)
(def *epistemic-decision-packstore-fault-count* (make-atomic-fxbox 0)) (def (epistemic-decision-packstore-fault-count) => :fixnum (atomic-fxbox-ref *epistemic-decision-packstore-fault-count* (memory-order acquire))) (def (reset-epistemic-decision-packstore-fault-count!) => :void (atomic-fxbox-set! *epistemic-decision-packstore-fault-count* 0 (memory-order release)) (void)) (def (%epistemic-decision-packstore-record-fault-false! _e) => :boolean (atomic-fxbox-fetch-add! *epistemic-decision-packstore-fault-count* 1 (memory-order relaxed)) #f)

(def +EDC-PACKSTORE-ABI-DIGEST+ #x00000D3C15100035)

;; 4-byte sidecar magic: "KDTX"
(def +kdtx-magic+ (u8vector 75 68 84 88))

(defstruct decision-packstore-commit-receipt
  ((ok?         : :boolean)
   (generation  : :fixnum)
   (entries     : :fixnum)
   (payload-crc : :fixnum)
   (status      : :symbol))
  transparent: #t
  final: #t)

(defstruct decision-packstore-hydrate-receipt
  ((ok?             : :boolean)
   (generation      : :fixnum)
   (hydrated-count  : :fixnum)
   (skipped-dirty   : :fixnum)
   (status          : :symbol))
  transparent: #t
  final: #t)

(def (decision-packstore-texts-path (store-dir : :string) (gen : :fixnum)) => :string
  (string-append store-dir "/decision_texts_" (number->string gen) ".bin"))

(def (decision-packstore-make-seal (model-id : :string)
                                   (head-kind : :string)
                                   (policy-epoch : :fixnum)
                                   (abi-digest : :fixnum := +EDC-PACKSTORE-ABI-DIGEST+))
  (epistemic-provenance-seal-create
    (decision-collapse-fnv-mix-string 2166136261 model-id)
    (decision-collapse-fnv-mix-string 2166136261 head-kind)
    abi-digest
    policy-epoch))

;; ============================================================================
;; 1. Per-Directory Commit Serialization & PID+Atomic-Nonce Staging (`REQ-SCAP-4`)
;; ============================================================================

;; Fixed-stripe owned-mutex commit table (64 stripes, zero unbounded map leak).
(def +packstore-dir-lock-stripes+ 64)
(def +packstore-max-sidecar-bytes+ 67108864) ;; 64 MiB fail-closed read cap
(def *packstore-tmp-nonce* (make-atomic-fxbox 0))
(def *packstore-dir-lock-stripes*
  (let ((v (make-vector +packstore-dir-lock-stripes+ #f)))
    (let lp ((i 0))
      (when (fx< i +packstore-dir-lock-stripes+)
        (vector-set! v i (make-completion-fifo-gate 'decision-packstore-stripe))
        (lp (fx+ i 1))))
    v))

(def (%store-dir-mutex (store-dir : :string))
  (let* ((key (with-catch (lambda (_) (atomic-fxbox-fetch-add! *epistemic-decision-packstore-fault-count* 1 (memory-order relaxed)) store-dir) (lambda () (host-storage-path-normalize store-dir))))
         (h   (decision-collapse-fnv-mix-string 2166136261 key))
         (idx (fxand h (fx- +packstore-dir-lock-stripes+ 1))))
    (vector-ref *packstore-dir-lock-stripes* idx)))

(def (%with-store-dir-lock (store-dir : :string) thunk)
  (with-completion-fifo-gate (%store-dir-mutex store-dir) (thunk)))

(def (%next-paired-disk-gen (store-dir : :string)) => :fixnum
  (let lp ((g (epistemic-slab-store-next-disk-gen store-dir)))
    (if (or (host-storage-file-exists? (epistemic-slab-pack-path store-dir g))
            (host-storage-file-exists? (decision-packstore-texts-path store-dir g)))
      (lp (fx+ g 1))
      g)))

(def (%text-hash (s : :string)) => :fixnum
  (fxmax 1 (decision-collapse-fnv-mix-string 2166136261 s)))

;; Wave-25 M41a non-laundering 60-bit provenance packing in `words[base + 7]`:
;;   bit 0 = active(1), bits 1..16 = namespace-id (0=native, >0=foreign), bits 17..48 = foreign-rev-epoch.
(def (%pack-provenance-word (ns : :fixnum) (frev : :fixnum)) => :fixnum
  (fxior 1
         (fxarithmetic-shift-left (fxand (fxmax 0 ns) #xFFFF) 1)
         (fxarithmetic-shift-left (fxand (fxmax 0 frev) #xFFFFFFFF) 17)))

(def (%unpack-provenance-ns (w : :fixnum)) => :fixnum
  (fxand (fxarithmetic-shift-right w 1) #xFFFF))

(def (%unpack-provenance-frev (w : :fixnum)) => :fixnum
  (fxand (fxarithmetic-shift-right w 17) #xFFFFFFFF))

(def (%packstore-cone-fresh? (dc : epistemic-decision-collapse)
                             (cone : :fixnum)
                             (slot-wep : :fixnum)) => :boolean
  (let lp ((m cone))
    (if (fx= m 0)
      #t
      (let ((b (fxfirst-set-bit m)))
        (if (fx< slot-wep (epistemic-decision-collapse-bit-epoch dc b))
          #f
          (lp (fxand m (fx- m 1))))))))

;; ============================================================================
;; 2. Lock-Free Per-Slot SRFI-230 Seqlock Snapshot (`REQ-SCAP-1` / M37a + M41a)
;; ============================================================================

;; Snapshot clean, current-policy, unrevoked L0 decision slots into a flat `cap * +words-per-cell+` `u64vector`
;; under per-slot SRFI-230 seqlock verification (`s1` even, ARM64 acquire fence, `s1 == s2 == s3`)
;; and post-read policy/dirty/epoch/foreign-rev-epoch fences, preserving `(ns, frev)` in word 7.
;; Returns `(values cap words cnt texts snap-pol)`.
(def (%slab->words-with-policy (dc : epistemic-decision-collapse))
  (let* ((cap      (epistemic-decision-collapse-cap dc))
         (slab     (epistemic-decision-collapse-slab-u64 dc))
         (seqs     (epistemic-decision-collapse-slot-seqs dc))
         (wtxts    (epistemic-decision-collapse-slot-winner-texts dc))
         (pol-box  (epistemic-decision-collapse-policy-epoch-box dc))
         (dir-box  (epistemic-decision-collapse-dirty-mask-box dc))
         (frev-box (epistemic-decision-collapse-foreign-rev-epoch-box dc))
         (cur-pol  (atomic-fxbox-ref pol-box (memory-order acquire)))
         (cur-frev (atomic-fxbox-ref frev-box (memory-order acquire)))
         (dirty    (atomic-fxbox-ref dir-box (memory-order acquire)))
         (words    (make-u64vector (fx* cap +words-per-cell+) 0)))
    (let lp ((s 0) (cnt 0) (texts '()))
      (if (fx>= s cap)
        (values cap words cnt (reverse texts) cur-pol)
        (let* ((sbase   (fx+ +EDC-SLAB-PAD-WORDS+ (fx* s +EDC-SLAB-STRIDE-WORDS+)))
               (seq-box (vector-ref seqs s)))
          ;; Bounded per-slot seqlock retry (up to 8 tries); skip fail-closed if contended!
          (let retry ((tries 0 :- :fixnum))
            (if (fx>= tries 8)
              (lp (fx+ s 1) cnt texts)
              (let ((s1 (atomic-fxbox-ref seq-box (memory-order acquire))))
                (if (fxodd? s1)
                  (retry (fx+ tries 1))
                  (let* ((k    (u64vector-ref slab sbase))
                         (cone (u64vector-ref slab (fx+ sbase 1)))
                         (wep  (u64vector-ref slab (fx+ sbase 2)))
                         (pol  (u64vector-ref slab (fx+ sbase 3)))
                         (win  (u64vector-ref slab (fx+ sbase 4)))
                         (pbp  (u64vector-ref slab (fx+ sbase 5)))
                         (ns   (u64vector-ref slab (fx+ sbase +EDC-OFF-NAMESPACE+)))
                         (frev (u64vector-ref slab (fx+ sbase +EDC-OFF-REV-EPOCH+)))
                         (txt  (vector-ref wtxts s))
                         (_f   (atomic-fence (memory-order acquire)))
                         (s2   (atomic-fxbox-ref seq-box (memory-order acquire))))
                    (if (not (fx= s1 s2))
                      (retry (fx+ tries 1))
                      (if (and (fx> k 0)
                               (fx= pol cur-pol)
                               (or (fx= ns 0)
                                   (and (fx= frev cur-frev)
                                        (fx= frev (atomic-fxbox-ref frev-box (memory-order acquire)))))
                               (fx= (fxand dirty cone) 0)
                               (fx>= win 0)
                               (fx>= pbp 0)
                               (fx<= pbp 10000)
                               (string? txt)
                               (%packstore-cone-fresh? dc cone wep)
                               ;; Post-snapshot epoch/policy/dirty/seqlock fence
                               (fx= pol (atomic-fxbox-ref pol-box (memory-order acquire)))
                               (fx= (fxand (atomic-fxbox-ref dir-box (memory-order acquire)) cone) 0)
                               (fx= s1 (atomic-fxbox-ref seq-box (memory-order acquire))))
                        (let ((base (fx* s +words-per-cell+))
                              (th   (%text-hash txt)))
                          (u64vector-set! words base          (mask-sixty-bit k))
                          (u64vector-set! words (fx+ base 1)  (mask-sixty-bit cone))
                          (u64vector-set! words (fx+ base 2)  (mask-sixty-bit wep))
                          (u64vector-set! words (fx+ base 3)  (mask-sixty-bit pol))
                          (u64vector-set! words (fx+ base 4)  (mask-sixty-bit win))
                          (u64vector-set! words (fx+ base 5)  (mask-sixty-bit pbp))
                          (u64vector-set! words (fx+ base 6)  (mask-sixty-bit th))
                          (u64vector-set! words (fx+ base 7)
                                          (mask-sixty-bit (%pack-provenance-word ns (if (fx> ns 0) frev 0))))
                          (lp (fx+ s 1) (fx+ cnt 1) (cons (cons s txt) texts)))
                        (lp (fx+ s 1) cnt texts)))))))))))))

;; Public 4-value snapshot API preserving exact signature compatibility.
(def (decision-packstore-slab->words (dc : epistemic-decision-collapse))
  (let-values (((cap words cnt texts _snap-pol) (%slab->words-with-policy dc)))
    (values cap words cnt texts)))

;; ============================================================================
;; 3. CRC32C Binary Winner-Text Sidecar (`Std.Ops` LE Codec) & Atomic Staging
;; ============================================================================

;; Sidecar layout:
;;   [0..3]         magic "KDTX"
;;   [4..7]         entry count (u32 LE via `Std.Ops`)
;;   per entry:     slot-idx (u32 LE), byte-len (u32 LE), utf8 bytes
;;   [end-4..end-1] Castagnoli CRC32C over bytes [0..end-5]
(def (%encode-texts-sidecar (entries : :list)) => :u8vector
  (let* ((encoded
          (map (lambda (p) (cons (car p) (string->utf8 (cdr p)))) entries))
         (body-bytes
          (let lp ((xs encoded) (acc 0))
            (if (null? xs)
              acc
              (lp (cdr xs) (fx+ acc 8 (u8vector-length (cdar xs)))))))
         (tot (fx+ 8 body-bytes 4))
         (buf (make-u8vector tot 0)))
    (subu8vector-move! +kdtx-magic+ 0 4 buf 0)
    (u8-put-u32-le! buf 4 (length encoded))
    (let lp ((xs encoded) (off 8))
      (if (null? xs)
        (let ((crc (crc32c-subu8vector buf 0 (fx- tot 4))))
          (u8-put-u32-le! buf (fx- tot 4) crc)
          buf)
        (let* ((p   (car xs))
               (sid (car p))
               (bs  (cdr p))
               (len (u8vector-length bs)))
          (u8-put-u32-le! buf off sid)
          (u8-put-u32-le! buf (fx+ off 4) len)
          (when (fx> len 0)
            (subu8vector-move! bs 0 len buf (fx+ off 8)))
          (lp (cdr xs) (fx+ off 8 len)))))))

;; Decode & CRC32C-verify binary text sidecar. Returns hash-table `slot-idx -> string` or `#f`.
(def (%decode-texts-sidecar (buf : :u8vector))
  (let ((len (u8vector-length buf)))
    (if (or (fx< len 12)
            (not (fx= (u8vector-ref buf 0) (u8vector-ref +kdtx-magic+ 0)))
            (not (fx= (u8vector-ref buf 1) (u8vector-ref +kdtx-magic+ 1)))
            (not (fx= (u8vector-ref buf 2) (u8vector-ref +kdtx-magic+ 2)))
            (not (fx= (u8vector-ref buf 3) (u8vector-ref +kdtx-magic+ 3))))
      #f
      (let* ((stored-crc (u8-ref-u32-le buf (fx- len 4)))
             (calc-crc   (crc32c-subu8vector buf 0 (fx- len 4))))
        (if (not (fx= stored-crc calc-crc))
          #f
          (let ((cnt (u8-ref-u32-le buf 4))
                (lim (fx- len 4))
                (ht  (make-hash-table)))
            (let lp ((i 0) (off 8))
              (cond
                ((fx>= i cnt) (if (fx= off lim) ht #f))
                ((fx> (fx+ off 8) lim) #f)
                (else
                 (let ((sid  (u8-ref-u32-le buf off))
                       (blen (u8-ref-u32-le buf (fx+ off 4))))
                   (if (or (fx< blen 0) (fx> (fx+ off 8 blen) lim))
                     #f
                     (with-catch
                       %epistemic-decision-packstore-record-fault-false!
                       (lambda ()
                         (let ((txt (utf8->string (subu8vector buf (fx+ off 8) (fx+ off 8 blen)))))
                           (hash-put! ht sid txt)
                           (lp (fx+ i 1) (fx+ off 8 blen))))))))))))))))

(def (%decision-lstat-info (path : :string))
  (with-catch %epistemic-decision-packstore-record-fault-false! (lambda () (host-storage-file-info path #f))))

;; Wait-free atomic staging with lstat no-follow target verification.
(def (%write-atomic-file! (path : :string) (bytes : :u8vector)) => :boolean
  (let ((existing (%decision-lstat-info path)))
    (if (and existing (not (eq? (host-file-info-type existing) 'regular)))
      #f
      (let* ((nonce (fx+ (atomic-fxbox-fetch-add! *packstore-tmp-nonce* 1 (memory-order acquire-release)) 1))
             (tmp   (string-append path ".tmp." (number->string (host-process-current-pid)) "." (number->string nonce))))
        (with-catch
          (lambda (_e)
            (with-catch %epistemic-decision-packstore-record-fault-false!
              (lambda () (when (host-storage-file-exists? tmp) (host-storage-delete-file tmp))))
            #f)
          (lambda ()
            (let ((p (host-storage-open-output-file (list path: tmp create: 'maybe truncate: #t))))
              (unwind-protect
                (begin
                  (host-port-write-subu8vector! bytes 0 (u8vector-length bytes) p)
                  (force-output p))
                (host-port-close-output! p)))
            (host-storage-rename-file tmp path)
            #t))))))

(def (%read-file-bytes (path : :string))
  (let ((info (%decision-lstat-info path)))
    (if (not (and info
                  (eq? (host-file-info-type info) 'regular)
                  (>= (host-file-info-size info) 0)
                  (<= (host-file-info-size info) +packstore-max-sidecar-bytes+)))
      #f
      (with-catch
        %epistemic-decision-packstore-record-fault-false!
        (lambda ()
          (let* ((sz   (host-file-info-size info))
                 (buf  (make-u8vector sz 0))
                 (p    (host-storage-open-input-file path)))
            (unwind-protect
              (let ((n (host-port-read-subu8vector! buf 0 sz p)))
                (if (fx= n sz) buf #f))
              (host-port-close-input! p))))))))

;; ============================================================================
;; 4. Serialized Paired A/B Commit & Dual-Gen Fallback Atomic Hydrate
;; ============================================================================

;; Crash-atomic alternating A/B commit of certified L0 decision verdicts.
;; Serialized per `store-dir` with exact paired generation across sidecar & pack.
(def (decision-packstore-commit! (store-dir : :string)
                                 (dc : epistemic-decision-collapse)
                                 (model-id : :string)
                                 (head-kind : :string)
                                 (simulate-crash-stage 'none))
  (host-storage-create-directory* store-dir)
  (%with-store-dir-lock store-dir
    (lambda ()
      (let-values (((cap words cnt texts snap-pol) (%slab->words-with-policy dc)))
        (if (not (fx= snap-pol (epistemic-decision-collapse-policy-epoch dc)))
          (make-decision-packstore-commit-receipt #f 0 cnt 0 'policy-epoch-drifted)
          (let* ((seal     (decision-packstore-make-seal model-id head-kind snap-pol))
                 (next-gen (%next-paired-disk-gen store-dir))
                 (tpath    (decision-packstore-texts-path store-dir next-gen))
                 (tbytes   (%encode-texts-sidecar texts)))
            (if (not (%write-atomic-file! tpath tbytes))
              (make-decision-packstore-commit-receipt #f next-gen cnt 0 'texts-write-failed)
              (let ((res (epistemic-slab-store-commit-raw!
                           store-dir cap words 0 seal simulate-crash-stage next-gen)))
                (make-decision-packstore-commit-receipt
                  (slab-commit-result-committed? res)
                  (slab-commit-result-generation res)
                  cnt
                  (slab-commit-result-payload-crc res)
                  (slab-commit-result-stage-halted res))))))))))

;; Verify one A/B raw candidate against its paired `decision_texts_<gen>.bin` sidecar
;; and extract validated entries (`#(k cone wep spol win pbp txt)`) BEFORE mutating `dc`.
;; Returns `(values ok? entries-or-status)`.
(def (%verify-candidate-with-sidecar (store-dir : :string)
                                     (cand : slab-raw-hydrate-result)
                                     (expected-cap : :fixnum))
  (let* ((gen    (slab-raw-hydrate-result-generation cand))
         (cap    (slab-raw-hydrate-result-capacity-slots cand))
         (words  (slab-raw-hydrate-result-words cand))
         (tpath  (decision-packstore-texts-path store-dir gen))
         (tbytes (%read-file-bytes tpath))
         (tht    (and (u8vector? tbytes) (%decode-texts-sidecar tbytes))))
    (if (or (not tht)
            (not (u64vector? words))
            (not (fx= cap expected-cap)))
      (values #f 'texts-corrupted-or-capacity-mismatch)
      (let lp ((s 0) (acc '()))
        (if (fx>= s cap)
          (values #t (reverse acc))
          (let* ((base (fx* s +words-per-cell+))
                 (flg  (u64vector-ref words (fx+ base 7)))
                 (k    (u64vector-ref words base)))
            (if (or (fx= (fxand flg 1) 0) (fx= k 0))
              (lp (fx+ s 1) acc)
              (let ((cone (u64vector-ref words (fx+ base 1)))
                    (wep  (u64vector-ref words (fx+ base 2)))
                    (spol (u64vector-ref words (fx+ base 3)))
                    (win  (u64vector-ref words (fx+ base 4)))
                    (pbp  (u64vector-ref words (fx+ base 5)))
                    (th   (u64vector-ref words (fx+ base 6)))
                    (ns   (%unpack-provenance-ns flg))
                    (frev (%unpack-provenance-frev flg))
                    (txt  (hash-get tht s)))
                (cond
                  ((or (fx< win 0) (fx< pbp 0) (fx> pbp 10000))
                   (values #f 'slot-bounds-corrupted))
                  ((and (string? txt) (fx= th (%text-hash txt)))
                   (lp (fx+ s 1)
                       (cons (vector k cone wep spol win pbp txt ns (if (fx> ns 0) frev 0))
                             acc)))
                  (else
                   (values #f 'text-hash-mismatch)))))))))))

;; Cold-start CRC32C + 4-tuple provenance + dual-generation A/B sidecar fallback +
;; monotonic bit-epoch atomic hydration into `dc` (`REQ-SCAP-2`, `REQ-SCAP-3`, `REQ-UDEP-3`).
(def (decision-packstore-hydrate! (store-dir : :string)
                                  (dc : epistemic-decision-collapse)
                                  (model-id : :string)
                                  (head-kind : :string))
  (let* ((pol  (epistemic-decision-collapse-policy-epoch dc))
         (cap  (epistemic-decision-collapse-cap dc))
         (seal (decision-packstore-make-seal model-id head-kind pol)))
    (let-values (((cands stale-cnt corrupt-cnt)
                  (epistemic-slab-store-hydrate-raw-candidates store-dir seal)))
      (if (null? cands)
        (make-decision-packstore-hydrate-receipt
          #f 0 0 0
          (cond ((fx> corrupt-cnt 0) 'corrupted)
                ((fx> stale-cnt 0) 'provenance-drift)
                (else 'clean-cold-start)))
        ;; Try verified A/B candidates in strict descending generation order (`max(A,B)` -> `min(A,B)`).
        (let lp ((rest cands) (idx 0) (last-err 'texts-corrupted-or-capacity-mismatch))
          (if (null? rest)
            (make-decision-packstore-hydrate-receipt #f 0 0 0 last-err)
            (let ((cand (car rest)))
              (let-values (((ok? entries-or-err) (%verify-candidate-with-sidecar store-dir cand cap)))
                (if (not ok?)
                  (lp (cdr rest) (fx+ idx 1) entries-or-err)
                  (let-values (((hyd-ok? hyd skip st)
                                (epistemic-decision-collapse-hydrate-slots-atomic!
                                  dc pol entries-or-err)))
                    (if (not hyd-ok?)
                      (make-decision-packstore-hydrate-receipt #f 0 0 0 st)
                      (make-decision-packstore-hydrate-receipt
                        #t
                        (slab-raw-hydrate-result-generation cand)
                        hyd
                        skip
                        (if (or (fx> idx 0) (slab-raw-hydrate-result-fallback-used? cand))
                          'hydrated-ab-fallback
                          'hydrated)))))))))))))

;; ============================================================================
;; 5. Native `:clan/poo/type` Sealed Record + Function. + `.mix` Contract & MOP
;; ============================================================================

(define-type (DecisionCommitReceiptType @ Type.)
  .element?: decision-packstore-commit-receipt?)

(define-type (DecisionHydrateReceiptType @ Type.)
  .element?: decision-packstore-hydrate-receipt?)

(define-type (EpistemicSealType @ Type.)
  .element?: epistemic-provenance-seal?)

(define-type (PackStoreAlistType @ Type.)
  .element?: list?)

(define-type EpistemicDecisionPackStoreContract
  (.cc (.mix (Record feature-name: [Symbol]
                     implementation-name: [Symbol]
                     complexity-class: [Symbol]
                     zero-ffi?: [(Exactly #t)]
                     abi-digest: [Integer]
                     describe: [(.cc Function. inputs: [] outputs: [PackStoreAlistType])]
                     assert-contract!: [(.cc Function. inputs: [] outputs: [Bool])]
                     admissible?: [(.cc Function. inputs: [Object] outputs: [Bool])]
                     capabilities: [(.cc Function. inputs: [] outputs: [PackStoreAlistType])]
                     diagnostics: [(.cc Function. inputs: [] outputs: [PackStoreAlistType])]
                     execute: [(.cc Function. inputs: [Object] outputs: [Object])]
                     specialize-for: [(.cc Function. inputs: [Object] outputs: [Object])]
                     make-seal: [(.cc Function. inputs: [String String Integer] outputs: [EpistemicSealType])]
                     texts-path: [(.cc Function. inputs: [String Integer] outputs: [String])]
                     commit!: [(.cc Function. inputs: [String EpistemicDecisionCollapseSlabType String String] outputs: [DecisionCommitReceiptType])]
                     hydrate!: [(.cc Function. inputs: [String EpistemicDecisionCollapseSlabType String String] outputs: [DecisionHydrateReceiptType])])
             EngineProtocolContract)
       identity: 'std/algorithms/epistemic-decision-packstore-contract
       sealed: #t))

(.def (EpistemicDecisionPackStore. @ [AlgorithmEngineBase.])
  feature-name: 'epistemic-decision-packstore
  implementation-name: 'seqlock-consistent-ab-decision-collapse-packstore
  complexity-class: 'O-linear-slab-hydrate
  zero-ffi?: #t
  abi-digest: +EDC-PACKSTORE-ABI-DIGEST+
  make-seal: (lambda (model-id head-kind pol)
               (decision-packstore-make-seal model-id head-kind pol))
  texts-path: (lambda (dir gen) (decision-packstore-texts-path dir gen))
  commit!: (lambda (dir dc model-id head-kind)
             (decision-packstore-commit! dir dc model-id head-kind))
  hydrate!: (lambda (dir dc model-id head-kind)
              (decision-packstore-hydrate! dir dc model-id head-kind)))

(def (derive-epistemic-decision-packstore (overrides :~ (lambda (x) (element? Object x))))
  (let ((derived (.mix overrides EpistemicDecisionPackStore.)))
    (unless (element? EpistemicDecisionPackStoreContract derived)
      (error "derive-epistemic-decision-packstore: derived prototype violates sealed EpistemicDecisionPackStoreContract"
             derived))
    derived))

;; ADR-0203 Tracked CLOS-MOP Specialization (`REQ-SCAP-5` / Defect M37e)
(def (%packstore-ctx-get ctx key default)
  (let ((p (and (list? ctx) (assq key ctx))))
    (if p (cdr p) default)))

(defmethod/tracked (engine-contract-admissible? (eng (prototype EpistemicDecisionPackStore.)) ctx)
  (qualifier contract-and)
  (let ((seq-ok?  (%packstore-ctx-get ctx 'seqlock-consistent? #t))
        (ab-ok?   (%packstore-ctx-get ctx 'ab-sidecar-verified? #t))
        (pol-ok?  (%packstore-ctx-get ctx 'policy-matched? #t))
        (cone-ok? (%packstore-ctx-get ctx 'cone-fresh? #t))
        (pbp      (%packstore-ctx-get ctx 'prob-bp 10000)))
    (and (boolean? seq-ok?) seq-ok?
         (boolean? ab-ok?) ab-ok?
         (boolean? pol-ok?) pol-ok?
         (boolean? cone-ok?) cone-ok?
         (fixnum? pbp) (fx>= pbp 0) (fx<= pbp 10000))))

(defmethod/tracked (engine-capabilities (eng (prototype EpistemicDecisionPackStore.)))
  (qualifier policy-append)
  '(seqlock-consistent-snapshot
    dual-gen-ab-sidecar-fallback
    monotonic-bit-epoch-atomic-hydrate
    per-dir-serialized-paired-commit
    std-ops-le-codec))

(defmethod/tracked (engine-specialize (eng (prototype EpistemicDecisionPackStore.))
                                      (regime (prototype EpistemicServingRegime.)))
  '((strategy . cold-start-zero-gpu-ab-hydrate)
    (sidecar-fallback? . #t)
    (preserve-bit-epochs? . #t)))

(defmethod/tracked (engine-specialize (eng (prototype EpistemicDecisionPackStore.))
                                      (regime (prototype ColdNoveltyServingRegime.)))
  '((strategy . bypass-hydration-on-cold-novelty)
    (sidecar-fallback? . #t)
    (preserve-bit-epochs? . #t)))
