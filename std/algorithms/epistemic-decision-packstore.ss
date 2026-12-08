;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Ceiling XXXV Top-Level Yuanxu `Std.Algorithms` Engine:
;;; Durable Alternating A/B CRC32C Provenance-Gated Decision-Collapse PackStore
;;; (`std/algorithms/epistemic-decision-packstore.ss`).
;;;
;;; Formal anchors:
;;;   - Lean 4: `dev/proofs/lean/UnifiedDecisionEscalationAndDurablePackstoreSafety.lean`
;;;     (`thm_durable_packstore_provenance_and_crc_gate`,
;;;      `thm_durable_hydration_enables_zero_gpu_request_one`)
;;;   - Quint:  `dev/proofs/quint/unified_decision_escalation_packstore_spec.qnt`
;;;   - SysML:  `dev/sysml/compiler/structural-context/unified-decision-escalation-and-packstore.sysml`
;;;     (`REQ-UDEP-3`)
;;;
;;; Persists certified L0 `epistemic-decision-collapse` slabs through the
;;; alternating A/B dual-superblock CRC32C `EpistemicSlabPackStore.` with a
;;; CRC32C-checked canonical winner-text sidecar (`decision_texts_<gen>.bin`)
;;; and per-slot 56-bit text-hash verification. Strictly ZERO C/FFI imports,
;;; ZERO raw pointers (ASLR-safe), and fail-closed on any CRC bit-rot,
;;; provenance drift (model / head-kind / ABI / policy-epoch), or dirty cone.

(declare (not safe) (block))

(import :std/os/pid
        (only-in :clan/poo/object .cc .def .mix .o)
        (only-in :clan/poo/type define-type Type. Record Function. Symbol String Bool Object Exactly element?)
        (only-in :clan/poo/number Integer)
        (only-in "../ops/hash-ops.ss" crc32c-subu8vector)
        "../contracts/types.ss"
        "../contracts/objects.ss"
        "epistemic-tlb-slab.ss"
        "epistemic-slab-packstore.ss"
        "epistemic-decision-collapse.ss")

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
  EpistemicDecisionPackStore.)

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

;; Little-endian u32 helpers for binary text sidecar.
(def (%put-u32-le! (buf : :u8vector) (off : :fixnum) (val : :fixnum))
  (u8vector-set! buf off          (fxand val #xFF))
  (u8vector-set! buf (fx+ off 1)  (fxand (fxarithmetic-shift-right val 8) #xFF))
  (u8vector-set! buf (fx+ off 2)  (fxand (fxarithmetic-shift-right val 16) #xFF))
  (u8vector-set! buf (fx+ off 3)  (fxand (fxarithmetic-shift-right val 24) #xFF)))

(def (%get-u32-le (buf : :u8vector) (off : :fixnum)) => :fixnum
  (fxior (u8vector-ref buf off)
         (fxarithmetic-shift-left (u8vector-ref buf (fx+ off 1)) 8)
         (fxarithmetic-shift-left (u8vector-ref buf (fx+ off 2)) 16)
         (fxarithmetic-shift-left (u8vector-ref buf (fx+ off 3)) 24)))

(def (%text-hash (s : :string)) => :fixnum
  (fxmax 1 (decision-collapse-fnv-mix-string 2166136261 s)))

(def (%packstore-cone-fresh? dc cone slot-wep)
  (let lp ((m cone))
    (if (fx= m 0)
      #t
      (let ((b (fxfirst-set-bit m)))
        (if (fx< slot-wep (epistemic-decision-collapse-bit-epoch dc b))
          #f
          (lp (fxand m (fx- m 1))))))))

;; Pack clean, current-policy L0 decision slots into a flat `cap * 8` `u64vector`
;; (strictly unboxed 60-bit fixnums, matching `+words-per-cell+` = 8) AND return
;; a deterministic sorted list of `(slot-idx . winner-text)` pairs.
(def (decision-packstore-slab->words (dc : epistemic-decision-collapse))
  (let* ((cap     (epistemic-decision-collapse-cap dc))
         (slab    (epistemic-decision-collapse-slab-u64 dc))
         (wtxts   (epistemic-decision-collapse-slot-winner-texts dc))
         (cur-pol (epistemic-decision-collapse-policy-epoch dc))
         (dirty   (epistemic-decision-collapse-dirty-mask dc))
         (words   (make-u64vector (fx* cap +words-per-cell+) 0)))
    (let lp ((s 0) (cnt 0) (texts '()))
      (if (fx>= s cap)
        (values cap words cnt (reverse texts))
        (let* ((sbase (fx+ +EDC-SLAB-PAD-WORDS+ (fx* s +EDC-SLAB-STRIDE-WORDS+)))
               (k     (u64vector-ref slab sbase))
               (cone  (u64vector-ref slab (fx+ sbase 1)))
               (wep   (u64vector-ref slab (fx+ sbase 2)))
               (pol   (u64vector-ref slab (fx+ sbase 3)))
               (win   (u64vector-ref slab (fx+ sbase 4)))
               (pbp   (u64vector-ref slab (fx+ sbase 5)))
               (txt   (vector-ref wtxts s)))
          (if (and (fx> k 0)
                   (fx= pol cur-pol)
                   (fx= (fxand dirty cone) 0)
                   (%packstore-cone-fresh? dc cone wep)
                   (string? txt))
            (let ((base (fx* s +words-per-cell+))
                  (th   (%text-hash txt)))
              (u64vector-set! words base          (mask-sixty-bit k))
              (u64vector-set! words (fx+ base 1)  (mask-sixty-bit cone))
              (u64vector-set! words (fx+ base 2)  (mask-sixty-bit wep))
              (u64vector-set! words (fx+ base 3)  (mask-sixty-bit pol))
              (u64vector-set! words (fx+ base 4)  (mask-sixty-bit win))
              (u64vector-set! words (fx+ base 5)  (mask-sixty-bit pbp))
              (u64vector-set! words (fx+ base 6)  (mask-sixty-bit th))
              (u64vector-set! words (fx+ base 7)  1)
              (lp (fx+ s 1) (fx+ cnt 1) (cons (cons s txt) texts)))
            (lp (fx+ s 1) cnt texts)))))))

;; Encode binary text sidecar:
;;   [0..3]   magic "KDTX"
;;   [4..7]   entry count (u32 LE)
;;   per entry: slot-idx (u32 LE), byte-len (u32 LE), utf8 bytes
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
    (%put-u32-le! buf 4 (length encoded))
    (let lp ((xs encoded) (off 8))
      (if (null? xs)
        (let ((crc (crc32c-subu8vector buf 0 (fx- tot 4))))
          (%put-u32-le! buf (fx- tot 4) crc)
          buf)
        (let* ((p   (car xs))
               (sid (car p))
               (bs  (cdr p))
               (len (u8vector-length bs)))
          (%put-u32-le! buf off sid)
          (%put-u32-le! buf (fx+ off 4) len)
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
      (let* ((stored-crc (%get-u32-le buf (fx- len 4)))
             (calc-crc   (crc32c-subu8vector buf 0 (fx- len 4))))
        (if (not (fx= stored-crc calc-crc))
          #f
          (let ((cnt (%get-u32-le buf 4))
                (lim (fx- len 4))
                (ht  (make-hash-table)))
            (let lp ((i 0) (off 8))
              (cond
                ((fx>= i cnt) (if (fx= off lim) ht #f))
                ((fx> (fx+ off 8) lim) #f)
                (else
                 (let ((sid  (%get-u32-le buf off))
                       (blen (%get-u32-le buf (fx+ off 4))))
                   (if (fx> (fx+ off 8 blen) lim)
                     #f
                     (let ((txt (utf8->string (subu8vector buf (fx+ off 8) (fx+ off 8 blen)))))
                       (hash-put! ht sid txt)
                       (lp (fx+ i 1) (fx+ off 8 blen))))))))))))))

(def (%write-atomic-file! (path : :string) (bytes : :u8vector)) => :boolean
  (let ((tmp (string-append path ".tmp." (number->string (getpid)))))
    (with-catch
      (lambda (_e) #f)
      (lambda ()
        (let ((p (open-output-file (list path: tmp create: 'maybe truncate: #t))))
          (unwind-protect
            (begin
              (write-subu8vector bytes 0 (u8vector-length bytes) p)
              (force-output p))
            (close-output-port p)))
        (rename-file tmp path)
        #t))))

(def (%read-file-bytes (path : :string))
  (if (not (file-exists? path))
    #f
    (with-catch
      (lambda (_e) #f)
      (lambda ()
        (let* ((info (file-info path))
               (sz   (file-info-size info))
               (buf  (make-u8vector sz 0))
               (p    (open-input-file path)))
          (unwind-protect
            (let ((n (read-subu8vector buf 0 sz p)))
              (if (fx= n sz) buf #f))
            (close-input-port p)))))))

;; Crash-atomic alternating A/B commit of certified L0 decision verdicts.
(def (decision-packstore-commit! (store-dir : :string)
                                 (dc : epistemic-decision-collapse)
                                 (model-id : :string)
                                 (head-kind : :string)
                                 (simulate-crash-stage 'none))
  (create-directory* store-dir)
  (let-values (((cap words cnt texts) (decision-packstore-slab->words dc)))
    (let* ((pol      (epistemic-decision-collapse-policy-epoch dc))
           (seal     (decision-packstore-make-seal model-id head-kind pol))
           (next-gen (epistemic-slab-store-next-disk-gen store-dir))
           (tpath    (decision-packstore-texts-path store-dir next-gen))
           (tbytes   (%encode-texts-sidecar texts)))
      (if (not (%write-atomic-file! tpath tbytes))
        (make-decision-packstore-commit-receipt #f next-gen cnt 0 'texts-write-failed)
        (let ((res (epistemic-slab-store-commit-raw!
                     store-dir cap words 0 seal simulate-crash-stage)))
          (make-decision-packstore-commit-receipt
            (slab-commit-result-committed? res)
            (slab-commit-result-generation res)
            cnt
            (slab-commit-result-payload-crc res)
            (slab-commit-result-stage-halted res)))))))

;; Cold-start CRC32C + 4-tuple provenance + text-hash + clean-cone hydration
;; into `dc` (`REQ-UDEP-3`). Strictly fails closed (`hydrated-count = 0`) on
;; any CRC bit-rot, model/head-kind/policy drift, or missing/tampered text sidecar.
(def (decision-packstore-hydrate! (store-dir : :string)
                                  (dc : epistemic-decision-collapse)
                                  (model-id : :string)
                                  (head-kind : :string))
  (let* ((pol  (epistemic-decision-collapse-policy-epoch dc))
         (seal (decision-packstore-make-seal model-id head-kind pol))
         (raw  (epistemic-slab-store-hydrate-raw store-dir seal (epistemic-decision-collapse-cap dc))))
    (if (or (not (slab-raw-hydrate-result-hydrated-from-disk? raw))
            (fx<= (slab-raw-hydrate-result-generation raw) 0))
      (make-decision-packstore-hydrate-receipt
        #f 0 0 0
        (cond ((fx> (slab-raw-hydrate-result-rejected-corrupt raw) 0) 'corrupted)
              ((fx> (slab-raw-hydrate-result-rejected-stale raw) 0) 'provenance-drift)
              (else 'clean-cold-start)))
      (let* ((gen    (slab-raw-hydrate-result-generation raw))
             (cap    (slab-raw-hydrate-result-capacity-slots raw))
             (words  (slab-raw-hydrate-result-words raw))
             (tpath  (decision-packstore-texts-path store-dir gen))
             (tbytes (%read-file-bytes tpath))
             (tht    (and (u8vector? tbytes) (%decode-texts-sidecar tbytes))))
        (if (or (not tht)
                (not (u64vector? words))
                (not (fx= cap (epistemic-decision-collapse-cap dc))))
          (make-decision-packstore-hydrate-receipt #f 0 0 0 'texts-corrupted-or-capacity-mismatch)
          (let ((dirty (epistemic-decision-collapse-dirty-mask dc)))
            ;; Stage 1: Verify EVERY active slot's text-hash BEFORE mutating `dc` (all-or-nothing!).
            (let lp-chk ((s 0))
              (if (fx>= s cap)
                ;; Stage 2: Populate verified clean-cone entries into `dc` via seqlock-safe `seal!`.
                (begin
                  (epistemic-decision-collapse-reset! dc)
                  (let ((cur-wep (epistemic-decision-collapse-world-epoch dc)))
                    (let lp-load ((s 0) (hyd 0) (skip 0))
                      (if (fx>= s cap)
                        (begin
                          (when (not (fx= dirty 0))
                            (epistemic-decision-collapse-retract-facts! dc dirty))
                          (make-decision-packstore-hydrate-receipt #t gen hyd skip 'hydrated))
                        (let* ((base (fx* s +words-per-cell+))
                               (flg  (u64vector-ref words (fx+ base 7)))
                               (k    (u64vector-ref words base)))
                          (if (or (fx= flg 0) (fx= k 0))
                            (lp-load (fx+ s 1) hyd skip)
                            (let ((cone (u64vector-ref words (fx+ base 1)))
                                  (spol (u64vector-ref words (fx+ base 3)))
                                  (win  (u64vector-ref words (fx+ base 4)))
                                  (pbp  (u64vector-ref words (fx+ base 5)))
                                  (txt  (hash-get tht s)))
                              (if (or (not (fx= spol pol))
                                      (not (fx= (fxand dirty cone) 0)))
                                (lp-load (fx+ s 1) hyd (fx+ skip 1))
                                (let ((ok? (epistemic-decision-collapse-seal!
                                             dc k cone cur-wep pol win
                                             (/ (exact->inexact pbp) 10000.0)
                                             txt #f #f 0.0)))
                                  (lp-load (fx+ s 1) (if ok? (fx+ hyd 1) hyd)
                                           (if ok? skip (fx+ skip 1))))))))))))
                (let* ((base (fx* s +words-per-cell+))
                       (flg  (u64vector-ref words (fx+ base 7)))
                       (k    (u64vector-ref words base)))
                  (if (or (fx= flg 0) (fx= k 0))
                    (lp-chk (fx+ s 1))
                    (let ((th  (u64vector-ref words (fx+ base 6)))
                          (txt (hash-get tht s)))
                      (if (and (string? txt) (fx= th (%text-hash txt)))
                        (lp-chk (fx+ s 1))
                        (make-decision-packstore-hydrate-receipt
                          #f 0 0 0 'text-hash-mismatch)))))))))))))

;; ============================================================================
;; Native `:clan/poo/type` Sealed Record + Function. + `.mix` Prototype Contract
;; (Zero ASCII digits in exported POO/Record/slot/symbol names!)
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
  implementation-name: 'alternating-dual-superblock-decision-collapse-packstore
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
