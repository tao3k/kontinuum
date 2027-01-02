;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure-Scheme Pure-Scheme Gerbil-Stdlib GGUF BPE Tokenizer (runtime feature contract).
;;;   Uses Gerbil 0.19 stdlib (`:std/io` `BufferedReader`, `:std/vector/u8vector`
;;;   native LE readers, built-in `utf8->string`/`string->utf8`, and `make-hash-table` /
;;;   `make-hash-table-eqv`) while storing the bulk 248K/262K vocab & merge tables
;;;   in Gambit still-object homogeneous vectors (`u8vector`/`u32vector`/`u16vector`)
;;;   so Gambit's copying GC heap never bloats (+0 MiB movable heap, ~15–22 MiB per
;;;   model reclaimed cleanly on close). ZERO C tokenizer FFI!

(import :std/sync/atomic :std/interface
        :tao3k/kontinuum/std/ops/atomic-cell-ops
        "types.ss"
        (only-in :clan/poo/object .def .o .@ .ref)
        :tao3k/kontinuum/std/ops/byte-codec-ops
        :tao3k/kontinuum/std/ops/binary-cursor-ops
        (only-in :tao3k/kontinuum/std/contracts/host-os-port-capability host-os-port-gc-collect!)
        :tao3k/kontinuum/runtime/emmu-kv/mesh-serving-sync-governor)

(export
  (import: "types.ss")
  make-gguf-tokenizer-iface

  GgufBpeTokenizer.
  open-gguf-bpe-tokenizer
  gguf-tok-vocab-size
  gguf-tok-eos-id
  gguf-tok-encode
  gguf-tok-encode-into!
  gguf-tok-decode-piece
  gguf-tok-close!
  gguf-tok-cache-stats)

(def +hash-empty+      +still-hash-empty+)
(def +vocab-cap+       262144)
(def +vocab-ht-size+   524288)
(def +vocab-ht-mask+   524287)
(def +max-specials+    256)

(.def (GgufBpeTokenizer. @ ByteLevelCodecOps.)
  engine-id:   'gguf-bpe-tokenizer
  role:        'pure-scheme-bpe-tokenizer
  source-path: ""
  tok-box:     #f
  closed-gate: #f
  vocab-size:  0
  eos-id:      -1)

;; Single-source delegation to `Std.Ops` (`std/ops/byte-codec-ops.ss`)
(def *byte->utf8* *gpt2-byte->utf8*)
(def (vocab-put! ht raw offs lens id off len)
  (still-vocab-put! ht +vocab-ht-mask+ raw offs lens id off len #t))
(def (vocab-get ht raw offs lens buf off len)
  (still-vocab-get ht +vocab-ht-mask+ raw offs lens buf off len))
(def (vocab-get-pair ht raw offs lens buf ao al bo bl)
  (still-vocab-get-pair ht +vocab-ht-mask+ raw offs lens buf ao al bo bl))
(def merge-put! still-merge-put!)
(def merge-get  still-merge-get)

;;; ============================================================================
;;; 3. GGUF Metadata Loader (Delegated to `std/ops/binary-cursor-ops`)
;;; ============================================================================

(def (scan-meta-positions buf end meta-cnt)
  (let ((tp #f) (ttp #f) (mp #f) (eos 151645) (exp-eos? #f))
    (let-values (((ok? _pos)
                  (gguf-scan-kv! buf end meta-cnt
                    (lambda (key vtype vpos _lim)
                      (match key
                        ("tokenizer.ggml.eos_token_id"
                         (when (or (fx= vtype 4) (fx= vtype 5))
                           (set! eos (u8-ref-u32-le buf vpos))
                           (set! exp-eos? #t)))
                        ("tokenizer.ggml.tokens"     (when (fx= vtype 9) (set! tp vpos)))
                        ("tokenizer.ggml.token_type" (when (fx= vtype 9) (set! ttp vpos)))
                        ("tokenizer.ggml.merges"     (when (fx= vtype 9) (set! mp vpos)))
                        (_ (void)))))))
      (values tp ttp mp eos exp-eos? ok?))))

(def (load-gguf-bpe-tables path)
  (let* ((buf0 (read-file-u8-prefix path (* 20 1024 1024)))
         (end0 (u8vector-length buf0)))
    (unless (gguf-header-valid? buf0)
      (error "gguf-bpe: invalid GGUF header" path))
    (let-values (((_ver _tc meta-cnt) (gguf-read-header buf0)))
      (let-values (((tp0 ttp0 mp0 eos0 ee0 ok0) (scan-meta-positions buf0 end0 meta-cnt)))
        (let-values (((buf tp ttp mp eos-id explicit-eos?)
                      (if (and ok0 tp0)
                        (values buf0 tp0 ttp0 mp0 eos0 ee0)
                        (let* ((buf1 (read-file-u8-prefix path (* 64 1024 1024)))
                               (end1 (u8vector-length buf1)))
                          (let-values (((tp1 ttp1 mp1 e1 ee1 _ok1)
                                        (scan-meta-positions buf1 end1 meta-cnt)))
                            (values buf1 tp1 ttp1 mp1 e1 ee1))))))
          (unless tp (error "gguf-bpe: tokenizer.ggml.tokens missing" path))
          (let* ((raw-cnt (u8-ref-u64-le buf (fx+ tp 4)))
                 (cnt (min raw-cnt +vocab-cap+))
                 (p-tok0 (fx+ tp 12))
                 (tot-bytes
                   (let lp ((id 0) (p p-tok0) (acc 0))
                     (if (fx>= id cnt) acc
                       (let ((sl (u8-ref-u64-le buf p)))
                         (lp (fx+ id 1) (fx+ p 8 sl) (fx+ acc (min sl 4096)))))))
                 (raw-u8 (make-u8vector (max 1 tot-bytes) 0))
                 (tok-offs (make-u32vector cnt 0))
                 (tok-lens (make-u16vector cnt 0))
                 (vht (make-u32vector +vocab-ht-size+ +hash-empty+))
                 (sp-seen (make-hash-table-eqv))
                 (sp-first (make-hash-table-eqv))
                 (sp-list '())
                 (num-sp 0)
                 (fb-eos -1)
                 (fb-prio 0))
            (def (reg-special! id)
              (when (and (fx< id cnt) (fx< num-sp +max-specials+) (not (hash-get sp-seen id)))
                (let ((tl (u16vector-ref tok-lens id)))
                  (when (fx> tl 0)
                    (let* ((off (u32vector-ref tok-offs id))
                           (dec (decode-byte-level-string (utf8->string raw-u8 off (fx+ off tl)))))
                      (when (fx> (string-length dec) 0)
                        (hash-put! sp-seen id #t)
                        (hash-put! sp-first (char->integer (string-ref dec 0)) #t)
                        (set! sp-list (cons (cons dec id) sp-list))
                        (set! num-sp (fx+ num-sp 1))))))))
            ;; 1. Pack compact raw token bytes + transient `u32vector` vocab table (0 movable GC strings!)
            (let lp ((id 0) (p p-tok0) (dst 0))
              (when (fx< id cnt)
                (let* ((sl (u8-ref-u64-le buf p))
                       (src (fx+ p 8))
                       (clen (min sl 4096)))
                  (when (fx> clen 0) (subu8vector-move! buf src (fx+ src clen) raw-u8 dst))
                  (u32vector-set! tok-offs id dst)
                  (u16vector-set! tok-lens id clen)
                  (vocab-put! vht raw-u8 tok-offs tok-lens id dst clen)
                  (when (gguf-control-token-bytes? buf src clen)
                    (reg-special! id)
                    (match (utf8->string buf src (fx+ src clen))
                      ((or "<|im_end|>" "<|eot_id|>")
                       (set! fb-eos id) (set! fb-prio 2))
                      ((or "<|end_of_text|>" "<|endoftext|>" "</s>")
                       (when (fx< fb-prio 1) (set! fb-eos id) (set! fb-prio 1)))
                      (_ (void))))
                  (lp (fx+ id 1) (fx+ src sl) (fx+ dst clen)))))
            ;; 2. Precompute 256-entry single-byte `byte->id` (`1 KiB`)
            (let ((byte->id (make-s32vector 256 -1)))
              (let lp ((b 0))
                (when (fx< b 256)
                  (let* ((enc (vector-ref *byte->utf8* b))
                         (id (vocab-get vht raw-u8 tok-offs tok-lens enc 0 (u8vector-length enc))))
                    (when (fx>= id 0) (s32vector-set! byte->id b id)))
                  (lp (fx+ b 1))))
              ;; 3. Control / user-defined token types
              (when ttp
                (let ((tt-et (u8-ref-u32-le buf ttp))
                      (tt-cnt (min (u8-ref-u64-le buf (fx+ ttp 4)) cnt)))
                  (when (or (fx= tt-et 4) (fx= tt-et 5))
                    (let lp ((id 0) (p (fx+ ttp 12)))
                      (when (fx< id tt-cnt)
                        (let ((tt (u8-ref-u32-le buf p)))
                          (when (or (fx= tt 3) (fx= tt 4)) (reg-special! id)))
                        (lp (fx+ id 1) (fx+ p 4)))))))
              ;; 4. Pack merges into still-object `u32vector` table (zero movable heap allocation!)
              (let-values (((ma mb mr mo mmask)
                            (if (not mp)
                              (values (make-u32vector 16 0) (make-u32vector 16 0)
                                      (make-u32vector 16 +hash-empty+) (make-u32vector 16 0) 15)
                              (let* ((mcnt (u8-ref-u64-le buf (fx+ mp 4)))
                                     (cap (next-pow2 (fx* mcnt 2) 1048576))
                                     (mask (fx- cap 1))
                                     (ma (make-u32vector cap 0))
                                     (mb (make-u32vector cap 0))
                                     (mr (make-u32vector cap +hash-empty+))
                                     (mo (make-u32vector cap 0)))
                                (let lp ((r 0) (p (fx+ mp 12)))
                                  (when (fx< r mcnt)
                                    (let* ((sl (u8-ref-u64-le buf p))
                                           (src (fx+ p 8))
                                           (send (fx+ src sl))
                                           (sp (u8-find-byte buf src send 32)))
                                      (when sp
                                        (let* ((al (fx- sp src)) (bo (fx+ sp 1)) (bl (fx- send bo)))
                                          (when (fx< (fx+ al bl) 4096)
                                            (let ((ida (vocab-get vht raw-u8 tok-offs tok-lens buf src al)))
                                              (when (fx>= ida 0)
                                                (let ((idb (vocab-get vht raw-u8 tok-offs tok-lens buf bo bl)))
                                                  (when (fx>= idb 0)
                                                    (let ((idm (vocab-get-pair vht raw-u8 tok-offs tok-lens buf src al bo bl)))
                                                      (when (fx>= idm 0)
                                                        (merge-put! ma mb mr mo mask ida idb r idm))))))))))
                                      (lp (fx+ r 1) send))))
                                (values ma mb mr mo mask)))))
                (vector cnt
                        (if (and (not explicit-eos?) (fx>= fb-eos 0)) fb-eos eos-id)
                        raw-u8 tok-offs tok-lens byte->id
                        ma mb mr mo mmask
                        (reverse sp-list) sp-first)))))))))

;;; ============================================================================
;;; 4. Stateless Pre-Tokenizer & Rank-Ordered BPE Encoder (Native Unicode Strings)
;;; ============================================================================

(def (qwen-letter? ch)
  (let ((cp (char->integer ch)))
    (or (and (fx>= cp 65) (fx<= cp 90))
        (and (fx>= cp 97) (fx<= cp 122))
        (and (fx>= cp #xc0) (not (fx= cp #xd7)) (not (fx= cp #xf7))
             (not (and (fx>= cp #x2000) (fx<= cp #x206f)))
             (not (and (fx>= cp #x3000) (fx<= cp #x303f)))
             (not (and (fx>= cp #xff00) (fx<= cp #xff0f)))
             (not (and (fx>= cp #xff1a) (fx<= cp #xff20)))))))

(def (qwen-digit? ch) (let ((cp (char->integer ch))) (and (fx>= cp 48) (fx<= cp 57))))
(def (qwen-space? ch) (let ((cp (char->integer ch))) (or (fx= cp 32) (and (fx>= cp 9) (fx<= cp 13)))))

(def (match-contraction s i end)
  (let ((rem (fx- end i)))
    (if (or (fx< rem 2) (not (char=? (string-ref s i) #\')))
      0
      (let ((c1 (char-downcase (string-ref s (fx+ i 1)))))
        (cond
          ((memv c1 '(#\s #\t #\m #\d)) 2)
          ((fx>= rem 3)
           (let ((c2 (char-downcase (string-ref s (fx+ i 2)))))
             (if (or (and (char=? c1 #\r) (char=? c2 #\e))
                     (and (char=? c1 #\v) (char=? c2 #\e))
                     (and (char=? c1 #\l) (char=? c2 #\l))) 3 0)))
          (else 0))))))

(def (bpe-encode-chunk! tbl chunk out-s32 out-pos cap)
  (let* ((byte->id (vector-ref tbl 5))
         (ma (vector-ref tbl 6)) (mb (vector-ref tbl 7))
         (mr (vector-ref tbl 8)) (mo (vector-ref tbl 9))
         (mmask (vector-ref tbl 10))
         (u8 (utf8-encode chunk))
         (len (u8vector-length u8)))
    (if (or (fx<= len 0) (fx>= out-pos cap)) 0
      (if (fx<= len 24)
        (let ((ids (make-s32vector 24 0)))
          (let lp ((i 0) (n 0))
            (if (fx>= i len)
              (cond ((fx= n 0) 0)
                    ((fx= n 1) (s32vector-set! out-s32 out-pos (s32vector-ref ids 0)) 1)
                    (else (bpe-merge-small! ma mb mr mo mmask ids n out-s32 out-pos cap)))
              (let ((id (s32vector-ref byte->id (u8vector-ref u8 i))))
                (if (fx>= id 0) (begin (s32vector-set! ids n id) (lp (fx+ i 1) (fx+ n 1))) (lp (fx+ i 1) n))))))
        (let ((ntok (make-s32vector len 0)) (nprev (make-s32vector len 0))
              (nnext (make-s32vector len 0)) (nver (make-u32vector len 0)))
          (let lp ((i 0) (n 0))
            (if (fx>= i len)
              (bpe-merge-nodes-heap! ma mb mr mo mmask ntok nprev nnext nver n out-s32 out-pos cap)
              (let ((id (s32vector-ref byte->id (u8vector-ref u8 i))))
                (if (fx>= id 0)
                  (begin (s32vector-set! ntok n id) (s32vector-set! nprev n (fx- n 1))
                         (s32vector-set! nnext n (fx+ n 1)) (lp (fx+ i 1) (fx+ n 1)))
                  (lp (fx+ i 1) n))))))))))

(def (encode-plain-span! tbl s start end out-s32 out-pos cap)
  (let lp ((i start) (tot 0))
    (if (or (fx>= i end) (fx>= (fx+ out-pos tot) cap))
      tot
      (let* ((ch (string-ref s i))
             (cl (match-contraction s i end))
             (clen
              (cond
                ((fx> cl 0) cl)
                ((qwen-letter? ch)
                 (let w ((j (fx+ i 1)))
                   (if (and (fx< j end) (qwen-letter? (string-ref s j))) (w (fx+ j 1)) (fx- j i))))
                ((and (not (char=? ch #\return)) (not (char=? ch #\newline))
                      (not (qwen-digit? ch)) (fx< (fx+ i 1) end)
                      (qwen-letter? (string-ref s (fx+ i 1))))
                 (let w ((j (fx+ i 2)))
                   (if (and (fx< j end) (qwen-letter? (string-ref s j))) (w (fx+ j 1)) (fx- j i))))
                ((qwen-digit? ch) 1)
                (else
                 (let* ((sp (if (and (char=? ch #\space) (fx< (fx+ i 1) end)
                                     (let ((c2 (string-ref s (fx+ i 1))))
                                       (and (not (qwen-space? c2)) (not (qwen-letter? c2)) (not (qwen-digit? c2)))))
                              (fx+ i 1) i))
                        (c0 (string-ref s sp)))
                   (cond
                     ((and (not (qwen-space? c0)) (not (qwen-letter? c0)) (not (qwen-digit? c0)))
                      (let p ((j (fx+ sp 1)))
                        (if (and (fx< j end)
                                 (let ((c2 (string-ref s j)))
                                   (and (not (qwen-space? c2)) (not (qwen-letter? c2)) (not (qwen-digit? c2)))))
                          (p (fx+ j 1))
                          (let nl ((k j))
                            (if (and (fx< k end) (memv (string-ref s k) '(#\return #\newline)))
                              (nl (fx+ k 1)) (fx- k i))))))
                     ((qwen-space? ch)
                      (let sp-lp ((j i) (has-nl? #f) (last-nl 0))
                        (if (and (fx< j end) (qwen-space? (string-ref s j)))
                          (if (memv (string-ref s j) '(#\return #\newline))
                            (sp-lp (fx+ j 1) #t (fx+ j 1))
                            (sp-lp (fx+ j 1) has-nl? last-nl))
                          (cond (has-nl? (fx- last-nl i))
                                ((and (fx< j end) (fx> (fx- j i) 1)) (fx- (fx- j i) 1))
                                (else (fx- j i))))))
                     (else 1))))))
             (emitted (bpe-encode-chunk! tbl (substring s i (fx+ i clen))
                                         out-s32 (fx+ out-pos tot) cap)))
        (lp (fx+ i clen) (fx+ tot emitted))))))

(def (string-match-at? s pos pat)
  (let ((plen (string-length pat)))
    (and (fx<= (fx+ pos plen) (string-length s))
         (let lp ((k 0))
           (cond ((fx>= k plen) #t)
                 ((char=? (string-ref s (fx+ pos k)) (string-ref pat k)) (lp (fx+ k 1)))
                 (else #f))))))

(def (bpe-encode-into! tbl text out-s32 max-ids)
  (let* ((sp-list  (vector-ref tbl 11))
         (sp-first (vector-ref tbl 12))
         (len (string-length text))
         (cap (min max-ids (s32vector-length out-s32))))
    (if (or (fx<= len 0) (fx<= cap 0))
      0
      (let lp ((i 0) (span-start 0) (tot 0))
        (cond
          ((or (fx>= i len) (fx>= tot cap))
           (if (and (fx> len span-start) (fx< tot cap))
             (fx+ tot (encode-plain-span! tbl text span-start len out-s32 tot cap))
             tot))
          ((and (pair? sp-list) (hash-get sp-first (char->integer (string-ref text i))))
           (let sp-lp ((rest sp-list) (best-id -1) (best-len 0))
             (if (null? rest)
               (if (fx>= best-id 0)
                 (let* ((t1 (if (fx> i span-start)
                              (fx+ tot (encode-plain-span! tbl text span-start i out-s32 tot cap))
                              tot))
                        (t2 (if (fx< t1 cap)
                              (begin (s32vector-set! out-s32 t1 best-id) (fx+ t1 1))
                              t1)))
                   (lp (fx+ i best-len) (fx+ i best-len) t2))
                 (lp (fx+ i 1) span-start tot))
               (let* ((pair (car rest))
                      (pat (car pair))
                      (plen (string-length pat)))
                 (if (and (fx> plen best-len) (string-match-at? text i pat))
                   (sp-lp (cdr rest) (cdr pair) plen)
                   (sp-lp (cdr rest) best-id best-len))))))
          (else (lp (fx+ i 1) span-start tot)))))))

;;; ============================================================================
;;; 5. Ref-Counted Shared Cache & Public API (Reclaims Still-Objects on Close!)
;;; ============================================================================

(def *gguf-bpe-cache* (create-mesh-refcount-cache 'gguf-bpe-cache))

(def (acquire-gguf-bpe-tables p-path)
  (mesh-refcount-cache-acquire!
    *gguf-bpe-cache*
    p-path
    (lambda () (load-gguf-bpe-tables p-path))
    after-load-fn: (lambda () (host-os-port-gc-collect!))))

(def (release-gguf-bpe-tables! p-path)
  (mesh-refcount-cache-release!
    *gguf-bpe-cache*
    p-path
    on-evict-fn: (lambda () (host-os-port-gc-collect!)))
  (void))

(def (gguf-tok-cache-stats)
  (mesh-refcount-cache-stats *gguf-bpe-cache*))

(def (open-gguf-bpe-tokenizer p-path)
  (let* ((tbl (acquire-gguf-bpe-tables p-path))
         (tok (.o (:: @ GgufBpeTokenizer.)
                source-path: p-path
                tok-box:     (make-atomic-box tbl)
                closed-gate: (create-mesh-oneshot-gate)
                vocab-size:  (vector-ref tbl 0)
                eos-id:      (vector-ref tbl 1))))
    (for-each (lambda (s) (.ref tok s))
              '(source-path tok-box closed-gate vocab-size eos-id))
    tok))

(def (gguf-tok-vocab-size tok) (.@ tok vocab-size))
(def (gguf-tok-eos-id tok) (.@ tok eos-id))

(def (gguf-tok-encode-into! tok text out-s32 max-ids)
  (let ((tbl (atomic-box-ref (.@ tok tok-box))))
    (unless tbl (error "gguf-tok-encode-into!: tokenizer closed"))
    (bpe-encode-into! tbl text out-s32 max-ids)))

(def (gguf-tok-encode tok text (max-ids 512))
  (let* ((buf (make-s32vector max-ids 0))
         (n (gguf-tok-encode-into! tok text buf max-ids)))
    (let lp ((i 0) (acc '()))
      (if (>= i n) (reverse acc) (lp (+ i 1) (cons (s32vector-ref buf i) acc))))))

(def (gguf-tok-decode-piece tok tid)
  (let ((tbl (atomic-box-ref (.@ tok tok-box))))
    (unless tbl (error "gguf-tok-decode-piece: tokenizer closed"))
    (let* ((vs (.@ tok vocab-size))
           (safe-id (if (> vs 0) (modulo (max 0 tid) vs) 0))
           (tl (u16vector-ref (vector-ref tbl 4) safe-id)))
      (if (fx<= tl 0) ""
        (let ((off (u32vector-ref (vector-ref tbl 3) safe-id)))
          (decode-byte-level-string (utf8->string (vector-ref tbl 2) off (fx+ off tl))))))))

(def (gguf-tok-close! tok)
  (let ((gate (.@ tok closed-gate)))
    (when (if (mesh-oneshot-gate? gate)
            (and (mesh-oneshot-gate-try-close! gate)
                 (begin (atomic-box-take! (.@ tok tok-box)) #t))
            (and (atomic-box-take! (.@ tok tok-box)) #t))
      (release-gguf-bpe-tables! (.@ tok source-path)))))

;; Canonical `:std/interface` adapter for `(decode +gguf-tokenizer)`.
(defstruct gguf-tokenizer-adapter () final: #t)

(defmethod {open-tokenizer gguf-tokenizer-adapter}
  (lambda (_self path) (open-gguf-bpe-tokenizer path)))

(defmethod {vocab-size gguf-tokenizer-adapter}
  (lambda (_self tok) (gguf-tok-vocab-size tok)))

(defmethod {eos-id gguf-tokenizer-adapter}
  (lambda (_self tok) (gguf-tok-eos-id tok)))

(defmethod {encode-into! gguf-tokenizer-adapter}
  (lambda (_self tok text out-s32 max-ids)
    (gguf-tok-encode-into! tok text out-s32 max-ids)))

(defmethod {encode gguf-tokenizer-adapter}
  (lambda (_self tok text max-ids)
    (gguf-tok-encode tok text max-ids)))

(defmethod {decode-piece gguf-tokenizer-adapter}
  (lambda (_self tok tid) (gguf-tok-decode-piece tok tid)))

(defmethod {close! gguf-tokenizer-adapter}
  (lambda (_self tok) (gguf-tok-close! tok)))

(defmethod {cache-stats gguf-tokenizer-adapter}
  (lambda (_self) (gguf-tok-cache-stats)))

(def (make-gguf-tokenizer-iface)
  (GgufTokenizerIface (make-gguf-tokenizer-adapter)))
