;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure-Scheme Byte-Level DFA Constrained Decoding Engine, First-Byte CSR
;;; Vocab Index & Lock-Free CAS Per-State Bitset Cache
;;; (`std/algorithms/byte-dfa.ss`, ADR-0191).
;;;
;;; Zero FFI imports, zero C-Stack Sandwich: every DFA transition, state-mask
;;; compilation, allowed-token enumeration, and forced jump-forward span runs
;;; natively in Gerbil/Gambit Scheme (100% SRFI-226 continuation-capturable).

(import :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate call-with-completion-fifo-gate)
        :tao3k/kontinuum/std/algorithms/vocab-bitset)

(export (struct-out dfa-tok-ops)
        (struct-out byte-dfa)
        byte-dfa-create
        byte-dfa-destroy!
        byte-dfa-num-states
        byte-dfa-start-state
        byte-dfa-cached-masks
        byte-dfa-vocab-size
        byte-dfa-cas-race-losses
        byte-dfa-set-accept!
        byte-dfa-set-trans!
        byte-dfa-set-trans-range!
        byte-dfa-is-accept?
        byte-dfa-match-utf8
        byte-dfa-step-token
        byte-dfa-get-state-mask
        byte-dfa-state-allowed-tokens-s32!
        byte-dfa-jump-forward-s32!
        (struct-out perm-byte-dfa)
        byte-dfa-mount-perm-csr
        byte-dfa-perm-step
        byte-dfa-perm-accept?
        byte-dfa-perm-match-bytes)

(def +dfa-max-states+ 65536)

;; Injected tokenizer read-only ops so `runtime/emmu-kv/` carries 0 FFI imports.
(defstruct dfa-tok-ops
  ((vocab-size-fn  : :t)
   (eos-id-fn      : :t)
   (piece-u8-fn    : :t)   ;; (tok id scratch-u8) -> len (<= 0 if empty)
   (special-ids-fn : :t))  ;; (tok out-s32 max-k) -> count of non-EOS special IDs
  final: #t)

;; Immutable lazily-built First-Byte CSR index per tokenizer.
;; Buckets all non-EOS, non-special tokens by `piece[0]` so sparse DFA states
;; touch only outgoing byte buckets instead of scanning all 152k-248k tokens.
(defstruct dfa-vocab-csr
  ((num-tokens  : :fixnum)
   (eos-id      : :fixnum)
   (special-u8  : :u8vector)   ;; 1 iff non-EOS special token
   (byte-offs   : :u32vector)  ;; length 257
   (tok-ids     : :s32vector)  ;; length n-entries
   (pieces      : :vector))    ;; vector of u8vector pieces (indexed identically to tok-ids)
  final: #t)

(def %csr-mu (make-completion-fifo-gate 'byte-dfa-csr))
(def %csr-cache (make-hash-table-eq))

(def (%get-or-build-csr (ops : dfa-tok-ops) tok)
  (and tok
       (let ((hit (call-with-completion-fifo-gate %csr-mu (lambda () (hash-get %csr-cache tok)))))
         (or hit
             (let* ((ntok (:- ((dfa-tok-ops-vocab-size-fn ops) tok) :fixnum))
                    (eos  (:- ((dfa-tok-ops-eos-id-fn ops) tok) :fixnum)))
               (if (fx<= ntok 0)
                 #f
                 (let* ((sp-u8  (make-u8vector ntok 0))
                        (sp-ids (make-s32vector 512 0))
                        (nsp    (:- ((dfa-tok-ops-special-ids-fn ops) tok sp-ids 512) :fixnum)))
                   (let slp ((i 0))
                     (when (fx< i nsp)
                       (let ((sid (s32vector-ref sp-ids i)))
                         (when (and (fx>= sid 0) (fx< sid ntok) (not (fx= sid eos)))
                           (u8vector-set! sp-u8 sid 1)))
                       (slp (fx+ i 1))))
                   (let ((counts  (make-u32vector 256 0))
                         (all-pcs (make-vector ntok #f))
                         (scratch (make-u8vector 256 0))
                         (piece-fn (dfa-tok-ops-piece-u8-fn ops))
                         (total   0))
                     (let plp ((id 0))
                       (when (fx< id ntok)
                         (unless (or (fx= id eos) (fx= (u8vector-ref sp-u8 id) 1))
                           (let ((plen (:- (piece-fn tok id scratch) :fixnum)))
                             (when (fx> plen 0)
                               (let ((pc (make-u8vector plen 0)))
                                 (if (fx<= plen (u8vector-length scratch))
                                   (subu8vector-move! scratch 0 plen pc 0)
                                   (let ((big (make-u8vector plen 0)))
                                     (piece-fn tok id big)
                                     (subu8vector-move! big 0 plen pc 0)))
                                 (vector-set! all-pcs id pc)
                                 (let ((b0 (u8vector-ref pc 0)))
                                   (u32vector-set! counts b0 (fx+ (u32vector-ref counts b0) 1))
                                   (set! total (fx+ total 1)))))))
                         (plp (fx+ id 1))))
                     (let ((offs    (make-u32vector 257 0))
                           (cursor  (make-u32vector 256 0))
                           (tids    (make-s32vector total 0))
                           (pcs     (make-vector total #f)))
                       (let olp ((b 0) (acc 0))
                         (if (fx>= b 256)
                           (u32vector-set! offs 256 acc)
                           (begin
                             (u32vector-set! offs b acc)
                             (u32vector-set! cursor b acc)
                             (olp (fx+ b 1) (fx+ acc (u32vector-ref counts b))))))
                       (let flp ((id 0))
                         (when (fx< id ntok)
                           (let ((pc (vector-ref all-pcs id)))
                             (when pc
                               (let* ((b0  (u8vector-ref pc 0))
                                      (pos (u32vector-ref cursor b0)))
                                 (u32vector-set! cursor b0 (fx+ pos 1))
                                 (s32vector-set! tids pos id)
                                 (vector-set! pcs pos pc))))
                           (flp (fx+ id 1))))
                       (let ((csr (make-dfa-vocab-csr ntok eos sp-u8 offs tids pcs)))
                         (call-with-completion-fifo-gate %csr-mu
                           (lambda ()
                             (let ((prev (hash-get %csr-cache tok)))
                               (if prev
                                 prev
                                 (begin (hash-put! %csr-cache tok csr) csr)))))))))))))))

(defstruct byte-dfa
  ((num-states-f      : :fixnum)
   (start-state-f     : :fixnum)
   (accept-u8         : :u8vector)
   (trans-s32         : :s32vector)   ;; length num-states * 256, -1 = dead
   (state-masks       : :vector)      ;; vector of vocab-bitset or #f
   (vocab-size-b      : :t)           ;; atomic-fxbox (0 until pinned)
   (cached-masks-b    : :t)           ;; atomic-fxbox
   (cas-race-losses-b : :t)           ;; atomic-fxbox
   (mu                : :t))
  final: #t)

(def (byte-dfa-create (num-states : :fixnum) (start-state : :fixnum))
  (if (or (fx<= num-states 0) (fx> num-states +dfa-max-states+)
          (fx< start-state 0) (fx>= start-state num-states))
    #f
    (make-byte-dfa num-states start-state
                   (make-u8vector num-states 0)
                   (make-s32vector (fx* num-states 256) -1)
                   (make-vector num-states #f)
                   (make-atomic-fxbox 0)
                   (make-atomic-fxbox 0)
                   (make-atomic-fxbox 0)
                   (make-completion-fifo-gate 'byte-dfa))))

(def (byte-dfa-destroy! dfa)
  (void))

(def (byte-dfa-num-states dfa)
  (if (byte-dfa? dfa) (byte-dfa-num-states-raw dfa) 0))

;; Use direct struct accessors under distinct local helpers.
(def (byte-dfa-num-states-raw (d : byte-dfa)) d.num-states-f)

(def (byte-dfa-start-state dfa)
  (if (byte-dfa? dfa) (byte-dfa-start-state-raw dfa) -1))
(def (byte-dfa-start-state-raw (d : byte-dfa)) d.start-state-f)

(def (byte-dfa-cached-masks dfa)
  (if (byte-dfa? dfa)
    (atomic-fxbox-ref (byte-dfa-cached-masks-b dfa) (memory-order acquire))
    0))

(def (byte-dfa-vocab-size dfa)
  (if (byte-dfa? dfa)
    (atomic-fxbox-ref (byte-dfa-vocab-size-b dfa) (memory-order acquire))
    0))

(def (byte-dfa-cas-race-losses dfa)
  (if (byte-dfa? dfa)
    (atomic-fxbox-ref (byte-dfa-cas-race-losses-b dfa) (memory-order acquire))
    0))

(def (byte-dfa-set-accept! dfa (state : :fixnum) (is-accept : :fixnum))
  (when (and (byte-dfa? dfa) (fx>= state 0) (fx< state (byte-dfa-num-states-raw dfa)))
    (u8vector-set! (byte-dfa-accept-u8 dfa) state (if (fx= is-accept 0) 0 1)))
  (void))

(def (byte-dfa-set-trans! dfa (from : :fixnum) (byte-val : :fixnum) (to : :fixnum))
  (when (and (byte-dfa? dfa)
             (fx>= from 0) (fx< from (byte-dfa-num-states-raw dfa))
             (fx>= byte-val 0) (fx< byte-val 256))
    (s32vector-set! (byte-dfa-trans-s32 dfa)
                    (fx+ (fxarithmetic-shift-left from 8) byte-val)
                    (if (and (fx>= to 0) (fx< to (byte-dfa-num-states-raw dfa))) to -1)))
  (void))

(def (byte-dfa-set-trans-range! dfa (from : :fixnum) (lo : :fixnum) (hi : :fixnum) (to : :fixnum))
  (when (and (byte-dfa? dfa)
             (fx>= from 0) (fx< from (byte-dfa-num-states-raw dfa))
             (fx>= lo 0) (fx<= lo hi) (fx< hi 256))
    (let ((tr   (byte-dfa-trans-s32 dfa))
          (base (fxarithmetic-shift-left from 8))
          (dest (if (and (fx>= to 0) (fx< to (byte-dfa-num-states-raw dfa))) to -1)))
      (let lp ((b lo))
        (when (fx<= b hi)
          (s32vector-set! tr (fx+ base b) dest)
          (lp (fx+ b 1))))))
  (void))

(def (byte-dfa-is-accept? dfa (state : :fixnum))
  (if (and (byte-dfa? dfa) (fx>= state 0) (fx< state (byte-dfa-num-states-raw dfa)))
    (u8vector-ref (byte-dfa-accept-u8 dfa) state)
    0))

(def (%step-bytes (tr : :s32vector) (s0 : :fixnum) (buf : :u8vector) (start : :fixnum) (len : :fixnum))
  (let lp ((i start) (s s0))
    (cond ((fx< s 0) -1)
          ((fx>= i len) s)
          (else
           (lp (fx+ i 1)
               (s32vector-ref tr (fx+ (fxarithmetic-shift-left s 8) (u8vector-ref buf i))))))))

(def (byte-dfa-match-utf8 dfa (str : :string))
  (if (not (byte-dfa? dfa))
    0
    (let* ((bytes (string->bytes str))
           (s     (%step-bytes (byte-dfa-trans-s32 dfa)
                               (byte-dfa-start-state-raw dfa)
                               bytes 0 (u8vector-length bytes))))
      (if (and (fx>= s 0) (fx= (u8vector-ref (byte-dfa-accept-u8 dfa) s) 1)) 1 0))))

(def (byte-dfa-step-token (ops : dfa-tok-ops) dfa tok (state : :fixnum) (token-id : :fixnum))
  (if (or (not (byte-dfa? dfa)) (not tok)
          (fx< state 0) (fx>= state (byte-dfa-num-states-raw dfa))
          (fx< token-id 0))
    -1
    (let ((csr (%get-or-build-csr ops tok)))
      (if (not csr)
        -1
        (let ((eos (dfa-vocab-csr-eos-id csr)))
          (cond
            ((fx= token-id eos)
             (if (fx= (u8vector-ref (byte-dfa-accept-u8 dfa) state) 1) state -1))
            ((or (fx>= token-id (dfa-vocab-csr-num-tokens csr))
                 (fx= (u8vector-ref (dfa-vocab-csr-special-u8 csr) token-id) 1))
             -1)
            (else
             (let* ((scratch (make-u8vector 256 0))
                    (plen    (:- ((dfa-tok-ops-piece-u8-fn ops) tok token-id scratch) :fixnum)))
               (if (fx<= plen 0)
                 -1
                 (if (fx<= plen (u8vector-length scratch))
                   (%step-bytes (byte-dfa-trans-s32 dfa) state scratch 0 plen)
                   (let ((big (make-u8vector plen 0)))
                     ((dfa-tok-ops-piece-u8-fn ops) tok token-id big)
                     (%step-bytes (byte-dfa-trans-s32 dfa) state big 0 plen))))))))))))

(def (%compile-state-mask (d : byte-dfa) (csr : dfa-vocab-csr) (vocab-size : :fixnum) (state : :fixnum))
  (let ((bs (vocab-bitset-create vocab-size)))
    (if (not bs)
      #f
      (let* ((tr   d.trans-s32)
             (base (fxarithmetic-shift-left state 8))
             (eos  (dfa-vocab-csr-eos-id csr))
             (offs (dfa-vocab-csr-byte-offs csr))
             (tids (dfa-vocab-csr-tok-ids csr))
             (pcs  (dfa-vocab-csr-pieces csr)))
        (when (and (fx= (u8vector-ref d.accept-u8 state) 1)
                   (fx>= eos 0) (fx< eos vocab-size))
          (vocab-bitset-allow! bs eos))
        (let blp ((b 0))
          (when (fx< b 256)
            (let ((s1 (s32vector-ref tr (fx+ base b))))
              (when (fx>= s1 0)
                (let ((lo (u32vector-ref offs b))
                      (hi (u32vector-ref offs (fx+ b 1))))
                  (let elp ((k lo))
                    (when (fx< k hi)
                      (let ((tid (s32vector-ref tids k)))
                        (when (fx< tid vocab-size)
                          (let* ((pc   (vector-ref pcs k))
                                 (plen (u8vector-length pc))
                                 (end  (if (fx= plen 1) s1 (%step-bytes tr s1 pc 1 plen))))
                            (when (fx>= end 0)
                              (vocab-bitset-allow! bs tid)))))
                      (elp (fx+ k 1)))))))
            (blp (fx+ b 1))))
        bs))))

(def (byte-dfa-get-state-mask (ops : dfa-tok-ops) dfa tok (vocab-size : :fixnum) (state : :fixnum))
  (if (or (not (byte-dfa? dfa)) (not tok) (fx<= vocab-size 0)
          (fx< state 0) (fx>= state (byte-dfa-num-states-raw dfa)))
    #f
    (let* ((vb  (byte-dfa-vocab-size-b dfa))
           (cur (atomic-fxbox-ref vb (memory-order acquire))))
      ;; Fail-closed vocab_size pinning parity with C11 invariant #2.
      (let ((pinned
             (cond
               ((fx= cur vocab-size) #t)
               ((fx= cur 0)
                (or (fx= (atomic-fxbox-compare-and-swap! vb 0 vocab-size (memory-order acquire-release)) 0)
                    (fx= (atomic-fxbox-ref vb (memory-order acquire)) vocab-size)))
               (else #f))))
        (if (not pinned)
          #f
          (let ((cached (vector-ref (byte-dfa-state-masks dfa) state)))
            (or cached
                (let ((csr (%get-or-build-csr ops tok)))
                  (if (not csr)
                    #f
                    (let ((cand (%compile-state-mask dfa csr vocab-size state)))
                      (if (not cand)
                        #f
                        (call-with-completion-fifo-gate (byte-dfa-mu dfa)
                          (lambda ()
                            (let ((prev (vector-ref (byte-dfa-state-masks dfa) state)))
                              (if prev
                                (begin
                                  (atomic-fxbox-fetch-add! (byte-dfa-cas-race-losses-b dfa) 1 (memory-order relaxed))
                                  prev)
                                (begin
                                  (vector-set! (byte-dfa-state-masks dfa) state cand)
                                  (atomic-fxbox-fetch-add! (byte-dfa-cached-masks-b dfa) 1 (memory-order release))
                                  cand))))))))))))))))

(def (byte-dfa-state-allowed-tokens-s32! (ops : dfa-tok-ops) dfa tok
                                         (vocab-size : :fixnum) (state : :fixnum)
                                         (max-k : :fixnum) out-s32)
  (let ((bs (byte-dfa-get-state-mask ops dfa tok vocab-size state)))
    (if (not bs)
      -1
      (let* ((w   (vocab-bitset-words bs))
             (nw  (vocab-bitset-n-words bs))
             (cap (if (and out-s32 (fx> max-k 0)) (fxmin max-k (s32vector-length out-s32)) 0)))
        (let wlp ((wi 0) (found 0))
          (if (fx>= wi nw)
            found
            (let ((mask (u64vector-ref w wi)))
              (if (= mask 0)
                (wlp (fx+ wi 1) found)
                (let ((base (fxarithmetic-shift-left wi 6)))
                  (let blp ((m mask) (cnt found))
                    (if (= m 0)
                      (wlp (fx+ wi 1) cnt)
                      (let* ((tz  (first-set-bit m))
                             (idx (fx+ base tz))
                             (m2  (bitwise-and m (- m 1))))
                        (if (fx< idx vocab-size)
                          (begin
                            (when (fx< cnt cap)
                              (s32vector-set! out-s32 cnt idx))
                            (blp m2 (fx+ cnt 1)))
                          (blp m2 cnt))))))))))))))

(def (byte-dfa-jump-forward-s32! (ops : dfa-tok-ops) dfa tok
                                 (vocab-size : :fixnum) (state : :fixnum)
                                 (max-len : :fixnum) out-s32 meta-s32)
  (if (or (not (byte-dfa? dfa)) (not tok) (fx<= max-len 0)
          (fx< state 0) (fx>= state (byte-dfa-num-states-raw dfa)))
    (begin
      (when (and meta-s32 (fx>= (s32vector-length meta-s32) 2))
        (s32vector-set! meta-s32 0 state)
        (s32vector-set! meta-s32 1 0))
      0)
    (let ((eos  (:- ((dfa-tok-ops-eos-id-fn ops) tok) :fixnum))
          (tmp2 (make-s32vector 2 0))
          (lim  (fxmin max-len (s32vector-length out-s32))))
      (let lp ((k 0) (s state))
        (if (fx>= k lim)
          (begin
            (s32vector-set! meta-s32 0 s)
            (s32vector-set! meta-s32 1 0)
            k)
          (let ((cnt (byte-dfa-state-allowed-tokens-s32! ops dfa tok vocab-size s 2 tmp2)))
            (if (not (fx= cnt 1))
              (begin
                (s32vector-set! meta-s32 0 s)
                (s32vector-set! meta-s32 1 0)
                k)
              (let ((tid (s32vector-ref tmp2 0)))
                (if (fx= tid eos)
                  (begin
                    (s32vector-set! out-s32 k tid)
                    (s32vector-set! meta-s32 0 s)
                    (s32vector-set! meta-s32 1 1)
                    (fx+ k 1))
                  (let ((ns (byte-dfa-step-token ops dfa tok s tid)))
                    (if (fx< ns 0)
                      (begin
                        (s32vector-set! meta-s32 0 s)
                        (s32vector-set! meta-s32 1 0)
                        k)
                      (begin
                        (s32vector-set! out-s32 k tid)
                        (lp (fx+ k 1) ns)))))))))))))

;; ============================================================================
;; Zero-Copy Pointer-Free `___PERM` CSR DFA Mount (Memory-Domain Matrix #2)
;; ============================================================================
;; Directly binds immutable `___PERM` `.o1` arrays (`state-offsets`, `edge-symbols`,
;; `edge-targets`, `accept-bitset`) into `runtime/emmu-kv/byte-dfa` with 0 copies,
;; 0 heap allocations, and 0 GC pointers on transition lookup.

(defstruct perm-byte-dfa
  ((num-states    : :fixnum)
   (state-offsets : :u32vector)
   (edge-symbols  : :u32vector)
   (edge-targets  : :u32vector)
   (accept-bitset : :u64vector))
  final: #t)

(def (byte-dfa-mount-perm-csr (num-states : :fixnum)
                              (state-offsets : :u32vector)
                              (edge-symbols : :u32vector)
                              (edge-targets : :u32vector)
                              (accept-bitset : :u64vector))
  (when (or (fx<= num-states 0)
            (not (fx= (##u32vector-length state-offsets) (fx+ num-states 1)))
            (not (fx= (##u32vector-length edge-symbols) (##u32vector-length edge-targets))))
    (error "byte-dfa-mount-perm-csr: invalid CSR geometry" num-states))
  (make-perm-byte-dfa num-states state-offsets edge-symbols edge-targets accept-bitset))

;; Zero-allocation binary search DFA step over mounted `___PERM` CSR arrays.
;; Returns next state fixnum, or `-1` on rejected transition.
(def (byte-dfa-perm-step (dfa : perm-byte-dfa) (state : :fixnum) (sym : :fixnum)) => :fixnum
  (if (or (##fx< state 0) (##fx>= state dfa.num-states))
    -1
    (let* ((offs dfa.state-offsets)
           (syms dfa.edge-symbols)
           (tgts dfa.edge-targets)
           (lo0  (:- (##u32vector-ref offs state) :fixnum))
           (hi0  (##fx- (:- (##u32vector-ref offs (##fx+ state 1)) :fixnum) 1)))
      (let lp ((lo lo0 :- :fixnum) (hi hi0 :- :fixnum)) => :fixnum
        (if (##fx> lo hi)
          -1
          (let* ((mid (##fxarithmetic-shift-right (##fx+ lo hi) 1))
                 (ms  (:- (##u32vector-ref syms mid) :fixnum)))
            (cond
              ((##fx= ms sym) (:- (##u32vector-ref tgts mid) :fixnum))
              ((##fx< ms sym) (lp (##fx+ mid 1) hi))
              (else           (lp lo (##fx- mid 1))))))))))

;; O(1) accept-state query over 60-bit-per-word unboxed `___PERM` bitset.
(def (byte-dfa-perm-accept? (dfa : perm-byte-dfa) (state : :fixnum)) => :boolean
  (if (or (##fx< state 0) (##fx>= state dfa.num-states))
    #f
    (let ((w-idx (##fxquotient state 60))
          (b-idx (##fxremainder state 60)))
      (if (##fx>= w-idx (##u64vector-length dfa.accept-bitset))
        #f
        (let ((word (:- (##u64vector-ref dfa.accept-bitset w-idx) :fixnum)))
          (not (##fx= (##fxand (##fxarithmetic-shift-right word b-idx) 1) 0)))))))

;; Zero-allocation full byte-sequence walk returning final state (`>= 0`) or `-1`.
(def (byte-dfa-perm-match-bytes (dfa : perm-byte-dfa) (start-state : :fixnum)
                                (buf : :u8vector) (start : :fixnum) (end : :fixnum))
  => :fixnum
  (let lp ((i start :- :fixnum) (st start-state :- :fixnum)) => :fixnum
    (if (or (##fx>= i end) (##fx< st 0))
      st
      (lp (##fx+ i 1) (byte-dfa-perm-step dfa st (##u8vector-ref buf i))))))
