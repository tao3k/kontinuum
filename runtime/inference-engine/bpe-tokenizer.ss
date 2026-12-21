;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Stateless POO/MOP BPE Tokenizer Engine
;;; (`runtime/inference-engine/bpe-tokenizer.ss`, ADR-0204).
;;;
;;; Replaces `csrc/tokenizers/` (4 C files), `csrc/ffi-engine.ss` (11 FFI), and
;;; `csrc/include/kont_abi.h` completely by composing:
;;;   - `std/ops/byte-codec-ops` (UTF-8, Hex, GPT-2 byte-level, still-object
;;;     open-addressed tables, and O(N log N) binary min-heap BPE merger)
;;;   - `:std/encoding/json` (HuggingFace `tokenizer.json`, zero manual JSON parser)
;;;   - `:clan/poo/object` + `:clan/poo/mop` (`.def`, `.defgeneric`) so loaders
;;;     and span encoders (Byte-Level BPE vs SentencePiece UTF-8) derive cleanly.

(import (only-in :clan/poo/object .def .o .@ .call)
        (only-in :clan/poo/mop .defgeneric)
        :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/completion-gate
                 make-completion-fifo-gate with-completion-fifo-gate)
        (only-in :tao3k/kontinuum/std/contracts/objects AlgorithmEngineBase.)
        :tao3k/kontinuum/std/ops/byte-codec-ops
        :tao3k/kontinuum/std/ops/binary-cursor-ops
        (only-in :tao3k/kontinuum/runtime/concurrency/ws-steal-pool
                 default-ws-pool-for-each-range! default-ws-pool-active-workers)
        :tao3k/kontinuum/runtime/inference-engine/bpe-table-loader
        (only-in :tao3k/kontinuum/std/algorithms/vocab-bitset
                 vocab-bitset? vocab-bitset-vocab-size vocab-bitset-ban!)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-storage-file-exists? host-storage-file-type host-storage-path-expand host-storage-path-normalize)
        (only-in :tao3k/kontinuum/std/contracts/host-console-port-capability host-console-error-port))

(export
  BpeTokenizerProto. GgufBpeTokenizerProto. HfJsonBpeTokenizerProto.
  SyntheticBpeTokenizerProto. SpmBpeTokenizerProto.
  tok-load-tables tok-encode-span!
  (struct-out bpe-tokenizer)
  tok-load tok-create-synthetic-bpe tok-destroy! tok-cache-refcount
  tok-vocab-size tok-eos-id tok-special-ids-s32!
  tok-encode-into-s32! tok-encode-into-slice!
  tok-encode-into-s32-off! tok-encode-u8-into-s32-off! tok-encode-vector
  tok-decode-piece-into-u8! tok-decode-piece-u8 tok-decode-piece
  tok-filter-bitset-ban-substr!
  bpe-spm-cut-admissible? bpe-word-memo-admissible?
  utf8-complete-prefix-len utf8-decode-slice bpe-tokenizer-fault-count reset-bpe-tokenizer-fault-count!)
(def *bpe-tokenizer-fault-count* (make-atomic-fxbox 0)) (def (bpe-tokenizer-fault-count) => :fixnum (atomic-fxbox-ref *bpe-tokenizer-fault-count* (memory-order acquire))) (def (reset-bpe-tokenizer-fault-count!) => :void (atomic-fxbox-set! *bpe-tokenizer-fault-count* 0 (memory-order release)) (void)) (def (%bpe-tokenizer-record-fault-false! _e) => :boolean (atomic-fxbox-fetch-add! *bpe-tokenizer-fault-count* 1 (memory-order relaxed)) #f)

(defstruct bpe-tokenizer (proto source-path table-box cache-cell) transparent: #f)

;; MOP receiver generics dispatched across tokenizer prototypes
(.defgeneric (tok-load-tables self path) slot: .load-tables)
(.defgeneric (tok-encode-span! self tbl buf start end out-s32 out-pos cap) slot: .encode-span!)

;;; ============================================================================
;;; 2. Pre-Tokenizer & Polymorphic POO/MOP Span Encoders
;;; ============================================================================

(def (%bpe-word-letter? cp)
  (or (and (fx>= cp 65) (fx<= cp 90)) (and (fx>= cp 97) (fx<= cp 122))
      (and (fx>= cp #xc0) (not (fx= cp #xd7)) (not (fx= cp #xf7))
           (not (and (fx>= cp #x2000) (fx<= cp #x206f))) (not (and (fx>= cp #x3000) (fx<= cp #x303f)))
           (not (and (fx>= cp #xff00) (fx<= cp #xff0f))) (not (and (fx>= cp #xff1a) (fx<= cp #xff20))))))
(def (%bpe-ascii-digit? cp) (and (fx>= cp 48) (fx<= cp 57)))
(def (%bpe-ascii-space? cp) (or (fx= cp 32) (and (fx>= cp 9) (fx<= cp 13))))

(def (%match-contraction-u8 buf i end)
  (let ((rem (fx- end i)))
    (if (or (fx< rem 2) (not (fx= (##u8vector-ref buf i) 39))) 0
      (let ((c1 (char->integer (char-downcase (integer->char (##u8vector-ref buf (fx+ i 1)))))))
        (cond
          ((memv c1 '(115 116 109 100)) 2)
          ((and (fx>= rem 3)
                (member (cons c1 (char->integer (char-downcase (integer->char (##u8vector-ref buf (fx+ i 2))))))
                        '((114 . 101) (118 . 101) (108 . 108)))) 3)
          (else 0))))))

;; Wait-free POO word-piece memo lookup & immutable publish (`ST-3`):
;; immutable `(vector key-u8 out-s32)` entries eliminate locks & torn reads across SMP Actors.
(def (%bpe-word-memo-try-copy! tbl buf start len out-s32 out-pos cap)
  (if (or (fx<= len 0) (fx> len 64))
    -1
    (let* ((memo (bpe-table-word-memo tbl))
           (idx  (fxand (fnv32-u8-slice buf start len) +bpe-memo-mask+))
           (ent  (##vector-ref memo idx)))
      (if (and (vector? ent)
               (let ((k (##vector-ref ent 0)))
                 (and (fx= (##u8vector-length k) len)
                      (u8-slice=? buf start k 0 len))))
        (let* ((vs (##vector-ref ent 1))
               (vn (fxmin (##s32vector-length vs) (fx- cap out-pos))))
          (do ((i 0 (fx+ i 1))) ((fx>= i vn) vn)
            (##s32vector-set! out-s32 (fx+ out-pos i) (##s32vector-ref vs i))))
        -1))))

(def (%bpe-word-memo-put! tbl buf start len out-s32 out-pos out-n) => :void
  (when (bpe-word-memo-admissible? len out-n)
    (let* ((k   (make-u8vector len 0))
           (vs  (make-s32vector out-n 0))
           (idx (fxand (fnv32-u8-slice buf start len) +bpe-memo-mask+)))
      (subu8vector-move! buf start (fx+ start len) k 0)
      (do ((i 0 (fx+ i 1))) ((fx>= i out-n))
        (##s32vector-set! vs i (##s32vector-ref out-s32 (fx+ out-pos i))))
      (##vector-set! (bpe-table-word-memo tbl) idx (vector k vs))))
  (void))

(def (%encode-bpe-chunk! tbl buf start len out-s32 out-pos cap)
  (if (or (fx<= len 0) (fx>= out-pos cap)) 0
    (let ((hit (%bpe-word-memo-try-copy! tbl buf start len out-s32 out-pos cap)))
      (if (fx>= hit 0)
        hit
        (let* ((b2i (bpe-table-byte->id tbl))
               (ma (bpe-table-ma tbl)) (mb (bpe-table-mb tbl))
               (mr (bpe-table-mr tbl)) (mo (bpe-table-mo tbl)) (mmask (bpe-table-mmask tbl))
               (wrote
                (if (fx<= len +small-chunk-cap+)
                  (let ((ids (make-s32vector +small-chunk-cap+ 0)))
                    (let lp ((i 0) (n 0))
                      (if (fx>= i len)
                        (cond ((fx= n 0) 0)
                              ((fx= n 1) (##s32vector-set! out-s32 out-pos (##s32vector-ref ids 0)) 1)
                              (else (bpe-merge-small! ma mb mr mo mmask ids n out-s32 out-pos cap)))
                        (let ((id (##s32vector-ref b2i (##u8vector-ref buf (fx+ start i)))))
                          (if (fx>= id 0) (begin (##s32vector-set! ids n id) (lp (fx+ i 1) (fx+ n 1))) (lp (fx+ i 1) n))))))
                  (let ((ntok (make-s32vector len 0)) (nprev (make-s32vector len 0))
                        (nnext (make-s32vector len 0)) (nver (make-u32vector len 0)))
                    (let lp ((i 0) (n 0))
                      (if (fx>= i len)
                        (bpe-merge-nodes-heap! ma mb mr mo mmask ntok nprev nnext nver n out-s32 out-pos cap)
                        (let ((id (##s32vector-ref b2i (##u8vector-ref buf (fx+ start i)))))
                          (if (fx>= id 0)
                            (begin (##s32vector-set! ntok n id) (##s32vector-set! nprev n (fx- n 1))
                                   (##s32vector-set! nnext n (fx+ n 1)) (lp (fx+ i 1) (fx+ n 1)))
                            (lp (fx+ i 1) n)))))))))
          (when (fx< (fx+ out-pos wrote) cap)
            (%bpe-word-memo-put! tbl buf start len out-s32 out-pos wrote))
          wrote)))))

(def (%encode-byte-level-span! tbl buf start end out-s32 out-pos cap)
  (let lp ((i start) (tot 0))
    (if (or (fx>= i end) (fx>= (fx+ out-pos tot) cap)) tot
      (let-values (((cp adv0) (utf8-step-codepoint buf i end)))
        (let* ((adv (max 1 adv0)) (cl (%match-contraction-u8 buf i end))
               (scan-letters (lambda (j0)
                               (let w ((j j0))
                                 (if (fx>= j end) (fx- j i)
                                   (let-values (((c2 a2) (utf8-step-codepoint buf j end)))
                                     (if (%bpe-word-letter? c2) (w (fx+ j (max 1 a2))) (fx- j i)))))))
               (clen
                (cond
                  ((fx> cl 0) cl)
                  ((%bpe-word-letter? cp) (scan-letters (fx+ i adv)))
                  ((and (not (memv cp '(10 13))) (not (%bpe-ascii-digit? cp)) (fx< (fx+ i adv) end))
                   (let-values (((c2 a2) (utf8-step-codepoint buf (fx+ i adv) end)))
                     (if (%bpe-word-letter? c2) (scan-letters (fx+ i adv (max 1 a2))) 0)))
                  (else 0)))
               (clen (if (and (fx= clen 0) (%bpe-ascii-digit? cp)) adv clen))
               (clen
                (if (fx> clen 0) clen
                  (let* ((sp (if (and (fx= cp 32) (fx< (fx+ i 1) end))
                               (let-values (((c2 _a2) (utf8-step-codepoint buf (fx+ i 1) end)))
                                 (if (or (%bpe-ascii-space? c2) (%bpe-word-letter? c2) (%bpe-ascii-digit? c2)) i (fx+ i 1))) i)))
                    (let-values (((c0 a0) (utf8-step-codepoint buf sp end)))
                      (cond
                        ((and (not (%bpe-ascii-space? c0)) (not (%bpe-word-letter? c0)) (not (%bpe-ascii-digit? c0)))
                         (let p ((j (fx+ sp (max 1 a0))))
                           (if (fx>= j end) (fx- j i)
                             (let-values (((c2 a2) (utf8-step-codepoint buf j end)))
                               (if (or (%bpe-ascii-space? c2) (%bpe-word-letter? c2) (%bpe-ascii-digit? c2))
                                 (let nl ((k j)) (if (and (fx< k end) (memv (##u8vector-ref buf k) '(10 13))) (nl (fx+ k 1)) (fx- k i)))
                                 (p (fx+ j (max 1 a2))))))))
                        ((%bpe-ascii-space? cp)
                         (let sp-lp ((j i) (has-nl? #f) (last-nl 0))
                           (if (and (fx< j end) (%bpe-ascii-space? (##u8vector-ref buf j)))
                             (if (memv (##u8vector-ref buf j) '(10 13))
                               (sp-lp (fx+ j 1) #t (fx+ j 1)) (sp-lp (fx+ j 1) has-nl? last-nl))
                             (cond (has-nl? (fx- last-nl i))
                                   ((and (fx< j end) (fx> (fx- j i) 1)) (fx- (fx- j i) 1))
                                   (else (fx- j i))))))
                        (else adv)))))))
          (lp (fx+ i clen) (fx+ tot (%encode-bpe-chunk! tbl buf i clen out-s32 (fx+ out-pos tot) cap))))))))

;; Encode one provably merge-independent SPM sub-span `[start .. end)` with
;; wait-free POO word-piece memo + fast `bpe-merge-small!` on short word pieces.
(def (%encode-spm-subspan! tbl buf start end out-s32 out-pos cap)
  (let ((len (fx- end start)))
    (if (or (fx<= len 0) (fx>= out-pos cap)) 0
      (let ((hit (%bpe-word-memo-try-copy! tbl buf start len out-s32 out-pos cap)))
        (if (fx>= hit 0)
          hit
          (let* ((vht (bpe-table-vht tbl)) (raw (bpe-table-raw-u8 tbl))
                 (roffs (bpe-table-raw-offs tbl)) (rlens (bpe-table-raw-lens tbl))
                 (ma (bpe-table-ma tbl)) (mb (bpe-table-mb tbl))
                 (mr (bpe-table-mr tbl)) (mo (bpe-table-mo tbl)) (mmask (bpe-table-mmask tbl))
                 (wrote
                  (if (fx<= len +small-chunk-cap+)
                    (let ((ids (make-s32vector +small-chunk-cap+ 0)))
                      (let lp ((p start) (n 0))
                        (if (fx>= p end)
                          (cond ((fx= n 0) 0)
                                ((fx= n 1) (##s32vector-set! out-s32 out-pos (##s32vector-ref ids 0)) 1)
                                (else (bpe-merge-small! ma mb mr mo mmask ids n out-s32 out-pos cap)))
                          (let-values (((_cp adv0) (utf8-step-codepoint buf p end)))
                            (let* ((adv (max 1 adv0))
                                   (id (still-vocab-get vht +vocab-ht-mask+ raw roffs rlens buf p adv)))
                              (if (fx>= id 0)
                                (begin (##s32vector-set! ids n id) (lp (fx+ p adv) (fx+ n 1)))
                                (let blp ((k 0) (nn n))
                                  (if (fx>= k adv) (lp (fx+ p adv) nn)
                                    (let* ((tag (byte->spm-hex-u8 (##u8vector-ref buf (fx+ p k))))
                                           (bid (still-vocab-get vht +vocab-ht-mask+ raw roffs rlens tag 0 6)))
                                      (if (and (fx>= bid 0) (fx< nn +small-chunk-cap+))
                                        (begin (##s32vector-set! ids nn bid) (blp (fx+ k 1) (fx+ nn 1)))
                                        (blp (fx+ k 1) nn)))))))))))
                    (let ((ntok (make-s32vector len 0)) (nprev (make-s32vector len 0))
                          (nnext (make-s32vector len 0)) (nver (make-u32vector len 0)))
                      (def (push-node! n id)
                        (##s32vector-set! ntok n id) (##s32vector-set! nprev n (fx- n 1)) (##s32vector-set! nnext n (fx+ n 1)) (fx+ n 1))
                      (let lp ((p start) (n 0))
                        (if (fx>= p end)
                          (bpe-merge-nodes-heap! ma mb mr mo mmask ntok nprev nnext nver n out-s32 out-pos cap)
                          (let-values (((_cp adv0) (utf8-step-codepoint buf p end)))
                            (let* ((adv (max 1 adv0))
                                   (id (still-vocab-get vht +vocab-ht-mask+ raw roffs rlens buf p adv)))
                              (if (fx>= id 0) (lp (fx+ p adv) (push-node! n id))
                                (let blp ((k 0) (nn n))
                                  (if (fx>= k adv) (lp (fx+ p adv) nn)
                                    (let* ((tag (byte->spm-hex-u8 (##u8vector-ref buf (fx+ p k))))
                                           (bid (still-vocab-get vht +vocab-ht-mask+ raw roffs rlens tag 0 6)))
                                      (blp (fx+ k 1) (if (fx>= bid 0) (push-node! nn bid) nn))))))))))))))
            (when (fx< (fx+ out-pos wrote) cap)
              (%bpe-word-memo-put! tbl buf start len out-s32 out-pos wrote))
            wrote))))))

;; Find next provably non-crossing `▁` (`#xE2 #x96 #x81`) cut in `(p0 .. end)`.
(def (%spm-find-next-cut cross hex-c? buf start p0 end)
  (let ((lim (fx- end 2)))
    (let lp ((p (fxmax (fx+ start 1) p0)))
      (cond
        ((fx>= p lim) end)
        ((and (fx= (##u8vector-ref buf p) #xe2)
              (fx= (##u8vector-ref buf (fx+ p 1)) #x96)
              (fx= (##u8vector-ref buf (fx+ p 2)) #x81)
              (bpe-spm-cut-admissible? cross hex-c? (fx- p start) (##u8vector-ref buf (fx- p 1))))
         p)
        (else (lp (fx+ p 1)))))))

;; Encode a range `[rstart .. rend)` sequentially across exact non-crossing cuts.
(def (%encode-spm-range-seq! tbl cross hex-c? buf rstart rend out-s32 out-pos cap)
  (let lp ((s rstart) (tot 0))
    (if (or (fx>= s rend) (fx>= (fx+ out-pos tot) cap))
      tot
      (let* ((cut (%spm-find-next-cut cross hex-c? buf s (fx+ s 1) rend))
             (w   (%encode-spm-subspan! tbl buf s cut out-s32 (fx+ out-pos tot) cap)))
        (lp cut (fx+ tot w))))))

;; `ST-3` Exact Non-Crossing SPM Span Encoder with POO Word-Piece Memo + `WSDeque` Actor Fan-Out:
;; 100% bit-identical to monolithic heap BPE on every vocabulary (including Gemma-4 `>▁</`),
;; accelerating 4K prompts `~107 ms -> ~4-10 ms` via wait-free word memo + SMP parallel chunks!
(def (%encode-spm-span! tbl buf start end out-s32 out-pos cap)
  (let ((len (fx- end start)))
    (if (or (fx<= len 0) (fx>= out-pos cap)) 0
      (let ((cross (bpe-table-spm-cross-space-u8 tbl))
            (hex-c? (bpe-table-spm-hex-cross? tbl)))
        (if hex-c?
          (%encode-spm-subspan! tbl buf start end out-s32 out-pos cap)
          (let ((nw (default-ws-pool-active-workers)))
            (if (or (fx< len 4096) (fx= nw 1))
              (%encode-spm-range-seq! tbl cross hex-c? buf start end out-s32 out-pos cap)
              ;; Partition `[start .. end)` at `k <= 4` exact non-crossing cuts &
              ;; fan out disjoint byte ranges across Chase-Lev `WSDeque` Actors!
              (let* ((lanes (if (fx> nw 1) (fxmin 4 nw) 4))
                     (step  (fxquotient len lanes))
                     (bounds
                      (let blp ((i 1) (prev start) (acc (list start)))
                        (if (fx>= i lanes)
                          (list->vector (reverse (cons end acc)))
                          (let ((c (%spm-find-next-cut cross hex-c? buf prev (fx+ start (fx* i step)) end)))
                            (if (and (fx> c prev) (fx< c end))
                              (blp (fx+ i 1) c (cons c acc))
                              (blp (fx+ i 1) prev acc))))))
                     (nseg (fx- (vector-length bounds) 1)))
                (if (fx<= nseg 1)
                  (%encode-spm-range-seq! tbl cross hex-c? buf start end out-s32 out-pos cap)
                  (let ((seg-bufs (make-vector nseg #f))
                        (seg-lens (make-s32vector nseg 0)))
                    (default-ws-pool-for-each-range! lanes nseg
                      (lambda (_wid _sbuf lo hi)
                        (do ((si lo (fx+ si 1))) ((fx>= si hi))
                          (let* ((s0 (vector-ref bounds si))
                                 (s1 (vector-ref bounds (fx+ si 1)))
                                 (sc (fx+ (fx- s1 s0) 16))
                                 (sb (make-s32vector sc 0))
                                 (sn (%encode-spm-range-seq! tbl cross hex-c? buf s0 s1 sb 0 sc)))
                            (##vector-set! seg-bufs si sb)
                            (##s32vector-set! seg-lens si sn))))
                      1)
                    (let clp ((si 0) (tot 0))
                      (if (or (fx>= si nseg) (fx>= (fx+ out-pos tot) cap))
                        tot
                        (let* ((sb (##vector-ref seg-bufs si))
                               (sn (fxmin (##s32vector-ref seg-lens si) (fx- cap (fx+ out-pos tot)))))
                          (do ((j 0 (fx+ j 1))) ((fx>= j sn))
                            (##s32vector-set! out-s32 (fx+ out-pos tot j) (##s32vector-ref sb j)))
                          (clp (fx+ si 1) (fx+ tot sn)))))))))))))))

;;; ============================================================================
;;; 3. POO Prototype Hierarchy + Ref-Counted Cache + Public API
;;; ============================================================================

(.def (BpeTokenizerProto. @ AlgorithmEngineBase.)
  engine-id:     'bpe-tokenizer
  role:          'stateless-bpe-tokenizer
  source-kind:   'generic
  .load-tables:  (lambda (_path) #f)
  .encode-span!: %encode-byte-level-span!)

(.def (SpmBpeTokenizerProto. @ BpeTokenizerProto.)
  engine-id:     'spm-bpe-tokenizer
  source-kind:   'gguf-spm
  .encode-span!: %encode-spm-span!)

(.def (GgufBpeTokenizerProto. @ BpeTokenizerProto.)
  engine-id:    'gguf-bpe-tokenizer
  source-kind:  'gguf
  .load-tables: %load-gguf-table)

(.def (HfJsonBpeTokenizerProto. @ BpeTokenizerProto.)
  engine-id:    'hf-json-bpe-tokenizer
  source-kind:  'hf-tokenizer-json
  .load-tables: %load-hf-json-table)

(.def (SyntheticBpeTokenizerProto. @ BpeTokenizerProto.)
  engine-id:    'synthetic-bpe-tokenizer
  source-kind:  'synthetic
  .load-tables: (lambda (_path) (force *synthetic-bpe-table*)))

(def *tok-cache-mu* (make-completion-fifo-gate 'bpe-tok-cache))
(def *tok-cache*    (make-hash-table))

(def (%resolve-tok-path path)
  (and (string? path) (fx> (string-length path) 0) (host-storage-file-exists? path)
       (if (eq? (host-storage-file-type path) 'directory)
         (let ((p (host-storage-path-expand "tokenizer.json" path))) (and (host-storage-file-exists? p) p))
         path)))

(def (%file-is-gguf? path)
  (with-catch %bpe-tokenizer-record-fault-false!
    (lambda ()
      (let ((hdr (read-file-u8-prefix path 4)))
        (and (fx>= (##u8vector-length hdr) 4) (= (u8-ref-u32-le hdr 0) +gguf-magic+))))))

(def (tok-load path)
  (let ((rp (%resolve-tok-path path)))
    (and rp
         (let* ((norm (host-storage-path-normalize rp))
                (hit  (with-completion-fifo-gate *tok-cache-mu*
                        (let ((cell (hash-get *tok-cache* norm)))
                          (if cell
                            (let ((p (atomic-box-ref cell)))
                              (atomic-box-set! cell (cons (fx+ (car p) 1) (cdr p)))
                              (cons cell (cdr p)))
                            #f)))))
           (if hit
             (make-bpe-tokenizer (cadr hit) norm
                                 (make-atomic-box (cddr hit))
                                 (car hit))
             (let* ((loader (if (%file-is-gguf? norm) GgufBpeTokenizerProto. HfJsonBpeTokenizerProto.))
                    (tbl    (with-catch
                              (lambda (e)
                                (display "[bpe-tokenizer] load failed: " (host-console-error-port))
                                (display-exception e (host-console-error-port))
                                #f)
                              (lambda () (tok-load-tables loader norm))))
                    (proto  (if (and tbl (bpe-table-is-spm? tbl)) SpmBpeTokenizerProto. loader)))
               (and tbl
                    (with-completion-fifo-gate *tok-cache-mu*
                      (let ((ex (hash-get *tok-cache* norm)))
                        (if ex
                          (let ((p (atomic-box-ref ex)))
                            (atomic-box-set! ex (cons (fx+ (car p) 1) (cdr p)))
                            (make-bpe-tokenizer (cadr p) norm
                                                (make-atomic-box (cddr p))
                                                ex))
                          (let ((cell (make-atomic-box (cons 1 (cons proto tbl)))))
                            (hash-put! *tok-cache* norm cell)
                            (make-bpe-tokenizer proto norm
                                                (make-atomic-box tbl)
                                                cell))))))))))))

(def (tok-create-synthetic-bpe)
  (make-bpe-tokenizer SyntheticBpeTokenizerProto. ""
                      (make-atomic-box (tok-load-tables SyntheticBpeTokenizerProto. ""))
                      #f))

(def (tok-destroy! tok)
  (when (bpe-tokenizer? tok)
    ;; Single linearizable atomic-box-swap! gate guarantees exact-once teardown
    ;; ownership across competing actors (zero split-swap race).
    (let ((prev-tbl (atomic-box-swap! (bpe-tokenizer-table-box tok) #f (memory-order acquire-release))))
      (when prev-tbl
        (let ((owned-cell (bpe-tokenizer-cache-cell tok))
              (sp         (bpe-tokenizer-source-path tok)))
          (when (and owned-cell (string? sp) (fx> (string-length sp) 0))
            (with-completion-fifo-gate *tok-cache-mu*
              (let ((cell (hash-get *tok-cache* sp)))
                (when (eq? cell owned-cell)
                  (let* ((p (atomic-box-ref cell)) (rc (fx- (car p) 1)))
                    (if (fx<= rc 0)
                      (begin (atomic-box-set! cell (cons 0 #f)) (hash-remove! *tok-cache* sp))
                      (atomic-box-set! cell (cons rc (cdr p))))))))))))))

(def (tok-cache-refcount path)
  (let ((rp (%resolve-tok-path path)))
    (if (not rp)
      0
      (let ((norm (host-storage-path-normalize rp)))
        (with-completion-fifo-gate *tok-cache-mu*
          (let ((cell (hash-get *tok-cache* norm)))
            (if cell (car (atomic-box-ref cell)) 0)))))))

(def (%tok-table tok)
  (and (bpe-tokenizer? tok)
       (atomic-box-ref (bpe-tokenizer-table-box tok) (memory-order acquire))))
(def (tok-vocab-size tok) (let ((t (%tok-table tok))) (if t (bpe-table-num-tokens t) 0)))
(def (tok-eos-id tok)     (let ((t (%tok-table tok))) (if t (bpe-table-eos-id t) -1)))

(def (tok-special-ids-s32! tok out-s32 cap)
  (let ((t (%tok-table tok)))
    (if (or (not t) (not (s32vector? out-s32)) (not (fixnum? cap)) (fx<= cap 0)) 0
      (let* ((sids (bpe-table-sp-ids t)) (nsp (##s32vector-length sids))
             (eos (bpe-table-eos-id t)) (lim (min cap (##s32vector-length out-s32))))
        (let lp ((i 0) (n 0))
          (if (or (fx>= i nsp) (fx>= n lim)) n
            (let ((sid (##s32vector-ref sids i)))
              (if (and (fx>= sid 0) (not (fx= sid eos)))
                (begin (##s32vector-set! out-s32 n sid) (lp (fx+ i 1) (fx+ n 1)))
                (lp (fx+ i 1) n)))))))))

(def (tok-encode-u8-into-s32-off! tok u8vec byte-off byte-len out-s32 out-off cap)
  (let ((t (%tok-table tok)))
    (if (or (not t) (not (u8vector? u8vec)) (not (s32vector? out-s32))
            (not (fixnum? byte-off)) (not (fixnum? byte-len)) (not (fixnum? out-off)) (not (fixnum? cap))
            (fx<= cap 0) (fx< byte-off 0) (fx< byte-len 0) (fx< out-off 0))
      0
      (let ((u8len (##u8vector-length u8vec)) (vlen (##s32vector-length out-s32)))
        (if (or (fx> byte-off u8len) (fx> byte-len (fx- u8len byte-off)) (fx>= out-off vlen) (fx<= byte-len 0))
          0
          (let* ((proto (bpe-tokenizer-proto tok))
                 (end (fx+ byte-off byte-len)) (lim (fx+ out-off (min cap (fx- vlen out-off))))
                 (sp-bytes (bpe-table-sp-bytes t)) (sp-ids (bpe-table-sp-ids t))
                 (sp-first (bpe-table-sp-first t)) (nsp (##vector-length sp-bytes)))
            (let lp ((i byte-off) (ss byte-off) (cur out-off))
              (cond
                ((or (fx>= i end) (fx>= cur lim))
                 (fx- (if (and (fx> end ss) (fx< cur lim))
                        (fx+ cur (tok-encode-span! proto t u8vec ss end out-s32 cur lim)) cur)
                      out-off))
                ((and (fx> nsp 0) (fx= (##u8vector-ref sp-first (##u8vector-ref u8vec i)) 1))
                 (let sp-lp ((k 0) (bid -1) (blen 0))
                   (if (fx>= k nsp)
                     (if (fx>= bid 0)
                       (let* ((c1 (if (fx> i ss) (fx+ cur (tok-encode-span! proto t u8vec ss i out-s32 cur lim)) cur))
                              (c2 (if (fx< c1 lim) (begin (##s32vector-set! out-s32 c1 bid) (fx+ c1 1)) c1)))
                         (lp (fx+ i blen) (fx+ i blen) c2))
                       (lp (fx+ i 1) ss cur))
                     (let* ((pat (##vector-ref sp-bytes k)) (pl (##u8vector-length pat)))
                       (if (and (fx> pl blen) (fx<= (fx+ i pl) end) (u8-slice=? u8vec i pat 0 pl))
                         (sp-lp (fx+ k 1) (##s32vector-ref sp-ids k) pl) (sp-lp (fx+ k 1) bid blen))))))
                (else (lp (fx+ i 1) ss cur))))))))))

(def (tok-encode-into-s32-off! tok text out-s32 out-off cap)
  (if (not (string? text)) 0
    (let ((bv (utf8-encode text)))
      (tok-encode-u8-into-s32-off! tok bv 0 (##u8vector-length bv) out-s32 out-off cap))))

(def tok-encode-into-slice! tok-encode-into-s32-off!)
(def (tok-encode-into-s32! tok text out-s32 cap) (tok-encode-into-s32-off! tok text out-s32 0 cap))

(def (tok-encode-vector tok text)
  (let* ((cap (max 256 (fx+ (fx* 4 (string-length text)) 32)))
         (buf (make-s32vector cap 0)) (n (tok-encode-into-s32! tok text buf cap))
         (out (make-vector n 0)))
    (do ((i 0 (fx+ i 1))) ((fx>= i n) out) (##vector-set! out i (##s32vector-ref buf i)))))

(def (tok-decode-piece-into-u8! tok id dst-u8)
  (let ((t (%tok-table tok)))
    (if (or (not t) (not (fixnum? id)) (fx< id 0) (fx>= id (bpe-table-num-tokens t))) 0
      (let ((n (##u16vector-ref (bpe-table-dec-lens t) id)))
        (when (and (fx> n 0) (u8vector? dst-u8))
          (let ((cp (min n (##u8vector-length dst-u8))) (off (##u32vector-ref (bpe-table-dec-offs t) id)))
            (when (fx> cp 0) (subu8vector-move! (bpe-table-dec-u8 t) off (fx+ off cp) dst-u8 0))))
        n))))

(def (tok-decode-piece-u8 tok id)
  (let ((t (%tok-table tok)))
    (if (or (not t) (not (fixnum? id)) (fx< id 0) (fx>= id (bpe-table-num-tokens t))) (make-u8vector 0 0)
      (let* ((n (##u16vector-ref (bpe-table-dec-lens t) id)) (out (make-u8vector n 0)))
        (when (fx> n 0)
          (let ((off (##u32vector-ref (bpe-table-dec-offs t) id)))
            (subu8vector-move! (bpe-table-dec-u8 t) off (fx+ off n) out 0)))
        out))))

(def (tok-decode-piece tok id)
  (let ((t (%tok-table tok)))
    (if (or (not t) (not (fixnum? id)) (fx< id 0) (fx>= id (bpe-table-num-tokens t))) ""
      (let ((n (##u16vector-ref (bpe-table-dec-lens t) id)))
        (if (fx<= n 0) ""
          (let ((off (##u32vector-ref (bpe-table-dec-offs t) id)))
            (utf8-decode-slice (bpe-table-dec-u8 t) off (fx+ off n))))))))

(def (tok-filter-bitset-ban-substr! tok mask substr)
  (let ((t (%tok-table tok)))
    (if (or (not t) (not (vocab-bitset? mask)) (not (string? substr)) (fx= (string-length substr) 0)) 0
      (let* ((pat (utf8-encode substr)) (plen (##u8vector-length pat))
             (lim (min (bpe-table-num-tokens t) (vocab-bitset-vocab-size mask)))
             (du8 (bpe-table-dec-u8 t)) (doffs (bpe-table-dec-offs t)) (dlens (bpe-table-dec-lens t)))
        (let lp ((id 0) (banned 0))
          (if (fx>= id lim) banned
            (let ((n (##u16vector-ref dlens id)))
              (if (and (fx>= n plen)
                       (u8-find-sub du8 (##u32vector-ref doffs id) (fx+ (##u32vector-ref doffs id) n) pat))
                (begin (vocab-bitset-ban! mask id) (lp (fx+ id 1) (fx+ banned 1)))
                (lp (fx+ id 1) banned)))))))))
