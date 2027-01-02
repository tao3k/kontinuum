;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Immutable Still-Object BPE Table Structure, SPM Boundary Mask Law,
;;; and GGUF / HuggingFace-JSON / Synthetic Loaders
;;; (`runtime/inference-engine/bpe-table-loader.ss`).

(import (only-in :std/encoding/json read-json JSONReadOptions)
        :tao3k/kontinuum/std/ops/byte-codec-ops
        :tao3k/kontinuum/std/ops/binary-cursor-ops
        :tao3k/kontinuum/runtime/inference-engine/bpe-snapshot-cache
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability
                 host-storage-call-with-input-file))

(export
  +vocab-cap+
  +vocab-ht-size+
  +vocab-ht-mask+
  +max-specials+
  +small-chunk-cap+
  +bpe-memo-size+
  +bpe-memo-mask+
  +json-read-opts+
  (struct-out bpe-table)
  bpe-spm-cut-admissible?
  bpe-word-memo-admissible?
  %build-spm-boundary-mask
  %make-bpe-table-ex
  %build-byte->id
  %pack-specials
  %eos-priority
  %scan-gguf-bpe-meta
  %load-gguf-table
  %bpe-table->snapshot-vec
  %snapshot-vec->bpe-table
  %load-hf-json-table
  %parse-hf-json-table
  *synthetic-bpe-table*)

(def +vocab-cap+       262144)
(def +vocab-ht-size+   524288)
(def +vocab-ht-mask+   524287)
(def +max-specials+    256)
(def +small-chunk-cap+ 24)
(def +bpe-memo-size+   4096)
(def +bpe-memo-mask+   4095)
(def +json-read-opts+  (JSONReadOptions key-as-symbol: #f array-as-vector: #f object-as-hash: #t))

;; Immutable still-object BPE tables (lock-free shared across Actor-Fanout threads)
(defstruct bpe-table
  (num-tokens eos-id is-spm?
   raw-u8 raw-offs raw-lens dec-u8 dec-offs dec-lens
   vht byte->id ma mb mr mo mmask sp-bytes sp-ids sp-first
   spm-cross-space-u8 spm-hex-cross? word-memo)
  transparent: #f)

;; Pure Lean-bound non-crossing SPM cut predicate (`ST-3`,
;; `spmCutAdmissible` in `ShannonTileSolverAndParallelBpeWaveLaw.lean`):
;; allows splitting strictly before UTF-8 `▁` (`0xE2 0x96 0x81`) at `p > 0`
;; iff NO vocabulary piece merges `prev-byte` into `▁` (zero model hardcodes!).
(def (bpe-spm-cut-admissible? (cross-u8 : :u8vector) (hex-cross? : :boolean)
                              (p : :fixnum) (prev-byte : :fixnum)) => :boolean
  (and (fx> p 0)
       (not hex-cross?)
       (fx>= prev-byte 0) (fx< prev-byte 256)
       (fx= (##u8vector-ref cross-u8 prev-byte) 0)))

;; Pure Lean-bound POO word-piece memo admission predicate (`ST-3`, `bpeWordMemoAdmissible`).
(def (bpe-word-memo-admissible? (span-len : :fixnum) (out-len : :fixnum)) => :boolean
  (and (fx>= span-len 1) (fx<= span-len 64)
       (fx>= out-len 1) (fx<= out-len 16)))

;; Dynamic O(V) vocabulary boundary scan computed once at `tok-load` time:
;; detects every `prev-byte` that precedes `▁` (`#xE2 #x96 #x81`) inside ANY token
;; in the loaded vocabulary (e.g. Gemma-4 `id=107068 ">▁</"` marks `0x3E` as non-splittable!).
(def (%build-spm-boundary-mask is-spm? num-tokens raw-u8 raw-offs raw-lens)
  (let ((cross (make-u8vector 256 0))
        (hex-c? #f))
    (when (and is-spm? (fx> num-tokens 0) (u8vector? raw-u8))
      (let ((rlim (##u8vector-length raw-u8)))
        (do ((id 0 (fx+ id 1))) ((fx>= id num-tokens))
          (let ((len (##u16vector-ref raw-lens id)))
            (when (fx>= len 4)
              (let ((off (##u32vector-ref raw-offs id)))
                (when (fx<= (fx+ off len) rlim)
                  (do ((i 1 (fx+ i 1))) ((fx> (fx+ i 2) (fx- len 1)))
                    (let ((p (fx+ off i)))
                      (when (and (fx= (##u8vector-ref raw-u8 p) #xe2)
                                 (fx= (##u8vector-ref raw-u8 (fx+ p 1)) #x96)
                                 (fx= (##u8vector-ref raw-u8 (fx+ p 2)) #x81))
                        (let ((prev (##u8vector-ref raw-u8 (fx- p 1))))
                          (##u8vector-set! cross prev 1)
                          (when (and (fx= prev 62) (fx>= i 6)
                                     (fx= (##u8vector-ref raw-u8 (fx- p 6)) 60)
                                     (fx= (##u8vector-ref raw-u8 (fx- p 5)) 48)
                                     (fx= (##u8vector-ref raw-u8 (fx- p 4)) 120))
                            (set! hex-c? #t)))))))))))))
    (values cross hex-c?)))

(def (%make-bpe-table-ex num-tokens eos-id is-spm?
                         raw-u8 raw-offs raw-lens dec-u8 dec-offs dec-lens
                         vht byte->id ma mb mr mo mmask sp-bytes sp-ids sp-first)
  (let-values (((cross hex-c?) (%build-spm-boundary-mask is-spm? num-tokens raw-u8 raw-offs raw-lens)))
    (make-bpe-table
      num-tokens eos-id is-spm?
      raw-u8 raw-offs raw-lens dec-u8 dec-offs dec-lens
      vht byte->id ma mb mr mo mmask sp-bytes sp-ids sp-first
      cross hex-c? (make-vector +bpe-memo-size+ #f))))

(def (%build-byte->id vht raw offs lens)
  (let ((b2i (make-s32vector 256 -1)))
    (do ((b 0 (fx+ b 1))) ((fx= b 256) b2i)
      (let* ((enc (##vector-ref *gpt2-byte->utf8* b))
             (id (still-vocab-get vht +vocab-ht-mask+ raw offs lens enc 0 (##u8vector-length enc))))
        (when (fx>= id 0) (##s32vector-set! b2i b id))))))

(def (%pack-specials sp-list)
  (let* ((rev (reverse sp-list))
         (nsp (length rev))
         (sids (make-s32vector nsp 0)))
    (let lp ((i 0) (xs rev))
      (when (pair? xs) (##s32vector-set! sids i (cdar xs)) (lp (fx+ i 1) (cdr xs))))
    (values (list->vector (map car rev)) sids)))

(def (%eos-priority s)
  (match s
    ((or "<|im_end|>" "<|eot_id|>" "<end_of_turn>") 2)
    ((or "<|end_of_text|>" "<|endoftext|>" "</s>" "<eos>") 1)
    (_ 0)))

;; Single-source GGUF metadata scan via `std/ops/binary-cursor-ops::gguf-scan-kv!`
(def (%scan-gguf-bpe-meta buf end meta-cnt)
  (let ((tp #f) (ttp #f) (mp #f) (eos -1) (ee? #f) (spm? #f))
    (let-values (((ok? _pos)
                  (gguf-scan-kv! buf end meta-cnt
                    (lambda (key vt vp _lim)
                      (match key
                        ("tokenizer.ggml.model"
                         (when (fx= vt 8)
                           (let-values (((mv _p) (gguf-read-string buf end vp)))
                             (when mv (set! spm? (not (string=? mv "gpt2")))))))
                        ("tokenizer.ggml.eos_token_id"
                         (when (or (fx= vt 4) (fx= vt 5))
                           (set! eos (u8-ref-u32-le buf vp)) (set! ee? #t)))
                        ("tokenizer.ggml.tokens"     (when (fx= vt 9) (set! tp vp)))
                        ("tokenizer.ggml.token_type" (when (fx= vt 9) (set! ttp vp)))
                        ("tokenizer.ggml.merges"     (when (fx= vt 9) (set! mp vp)))
                        (_ (void)))))))
      (values tp ttp mp eos ee? spm? ok?))))

(def (%load-gguf-table path)
  (let* ((buf0 (read-file-u8-prefix path (* 20 1024 1024)))
         (end0 (##u8vector-length buf0)))
    (and (gguf-header-valid? buf0)
         (let-values (((_ver _tc mc) (gguf-read-header buf0)))
           (let-values (((tp0 ttp0 mp0 e0 ee0 s0 ok0) (%scan-gguf-bpe-meta buf0 end0 mc)))
             (let-values (((buf tp ttp mp eos-id ee? spm?)
                           (if (and ok0 tp0) (values buf0 tp0 ttp0 mp0 e0 ee0 s0)
                             (let* ((b1 (read-file-u8-prefix path (* 64 1024 1024))))
                               (let-values (((t1 tt1 m1 e1 ee1 s1 _ok) (%scan-gguf-bpe-meta b1 (##u8vector-length b1) mc)))
                                 (values b1 t1 tt1 m1 e1 ee1 s1))))))
               (and tp
                    (let* ((cnt (min (u8-ref-u64-le buf (fx+ tp 4)) +vocab-cap+))
                           (p0 (fx+ tp 12))
                           (tot (let lp ((id 0) (p p0) (a 0))
                                  (if (fx>= id cnt) a
                                    (let ((sl (u8-ref-u64-le buf p)))
                                      (lp (fx+ id 1) (fx+ p 8 sl) (fx+ a (min sl 4096)))))))
                           (raw-u8 (make-u8vector (max 1 tot) 0))
                           (raw-offs (make-u32vector cnt 0)) (raw-lens (make-u16vector cnt 0))
                           (dec-u8 (if spm? raw-u8 (make-u8vector (max 1 tot) 0)))
                           (dec-offs (if spm? raw-offs (make-u32vector cnt 0)))
                           (dec-lens (if spm? raw-lens (make-u16vector cnt 0)))
                           (vht (make-u32vector +vocab-ht-size+ +still-hash-empty+))
                           (sp-seen (make-hash-table-eqv)) (sp-first (make-u8vector 256 0))
                           (sp-list '()) (nsp 0) (fb-eos -1) (fb-prio 0))
                      (def (reg-sp! id)
                        (when (and (fx< id cnt) (fx< nsp +max-specials+) (not (hash-get sp-seen id)))
                          (let ((dl (##u16vector-ref dec-lens id)))
                            (when (fx> dl 0)
                              (let* ((doff (##u32vector-ref dec-offs id)) (bv (make-u8vector dl 0)))
                                (subu8vector-move! dec-u8 doff (fx+ doff dl) bv 0)
                                (hash-put! sp-seen id #t) (##u8vector-set! sp-first (##u8vector-ref bv 0) 1)
                                (set! sp-list (cons (cons bv id) sp-list)) (set! nsp (fx+ nsp 1)))))))
                      (let lp ((id 0) (p p0) (rd 0) (dd 0))
                        (when (fx< id cnt)
                          (let* ((sl (u8-ref-u64-le buf p)) (src (fx+ p 8)) (cl (min sl 4096)))
                            (when (fx> cl 0) (subu8vector-move! buf src (fx+ src cl) raw-u8 rd))
                            (##u32vector-set! raw-offs id rd) (##u16vector-set! raw-lens id cl)
                            (still-vocab-put! vht +vocab-ht-mask+ raw-u8 raw-offs raw-lens id rd cl (not spm?))
                            (let ((dl (if spm? cl (decode-byte-level-into! raw-u8 rd cl dec-u8 dd))))
                              (unless spm? (##u32vector-set! dec-offs id dd) (##u16vector-set! dec-lens id dl))
                              (when (gguf-control-token-bytes? buf src cl)
                                (reg-sp! id)
                                (let ((pr (%eos-priority (utf8-decode-slice buf src (fx+ src cl)))))
                                  (when (fx> pr fb-prio) (set! fb-eos id) (set! fb-prio pr))))
                              (lp (fx+ id 1) (fx+ src sl) (fx+ rd cl) (fx+ dd dl))))))
                      (when (and ttp (memv (u8-ref-u32-le buf ttp) '(4 5)))
                        (let ((tc (min (u8-ref-u64-le buf (fx+ ttp 4)) cnt)))
                          (do ((id 0 (fx+ id 1)) (p (fx+ ttp 12) (fx+ p 4))) ((fx>= id tc))
                            (when (memv (u8-ref-u32-le buf p) '(3 4)) (reg-sp! id)))))
                      (let-values (((ma mb mr mo mmask)
                                    (if (not mp)
                                      (values (make-u32vector 16 0) (make-u32vector 16 0)
                                              (make-u32vector 16 +still-hash-empty+) (make-u32vector 16 0) 15)
                                      (let* ((mcnt (u8-ref-u64-le buf (fx+ mp 4)))
                                             (cap (next-pow2 (fx* mcnt 2) 1048576)) (mask (fx- cap 1))
                                             (ma (make-u32vector cap 0)) (mb (make-u32vector cap 0))
                                             (mr (make-u32vector cap +still-hash-empty+)) (mo (make-u32vector cap 0)))
                                        (let lp ((r 0) (p (fx+ mp 12)))
                                          (when (fx< r mcnt)
                                            (let* ((sl (u8-ref-u64-le buf p)) (src (fx+ p 8)) (se (fx+ src sl))
                                                   (sp (u8-find-byte buf src se 32)))
                                              (when sp
                                                (let* ((al (fx- sp src)) (bo (fx+ sp 1)) (bl (fx- se bo))
                                                       (ida (still-vocab-get vht +vocab-ht-mask+ raw-u8 raw-offs raw-lens buf src al))
                                                       (idb (and (fx>= ida 0) (still-vocab-get vht +vocab-ht-mask+ raw-u8 raw-offs raw-lens buf bo bl))))
                                                  (when (and idb (fx>= idb 0))
                                                    (let ((idm (still-vocab-get-pair vht +vocab-ht-mask+ raw-u8 raw-offs raw-lens buf src al bo bl)))
                                                      (when (fx>= idm 0) (still-merge-put! ma mb mr mo mask ida idb r idm))))))
                                              (lp (fx+ r 1) se))))
                                        (values ma mb mr mo mask))))
                                   ((sp-bytes sp-ids) (%pack-specials sp-list)))
                        (%make-bpe-table-ex
                          cnt (if (and (not ee?) (fx>= fb-eos 0)) fb-eos eos-id) spm?
                          raw-u8 raw-offs raw-lens dec-u8 dec-offs dec-lens
                          vht (%build-byte->id vht raw-u8 raw-offs raw-lens)
                          ma mb mr mo mmask sp-bytes sp-ids sp-first))))))))))

(def (%bpe-table->snapshot-vec tbl)
  (vector (bpe-table-num-tokens tbl) (bpe-table-eos-id tbl) (bpe-table-is-spm? tbl)
          (bpe-table-raw-u8 tbl) (bpe-table-raw-offs tbl) (bpe-table-raw-lens tbl)
          (bpe-table-dec-u8 tbl) (bpe-table-dec-offs tbl) (bpe-table-dec-lens tbl)
          (bpe-table-vht tbl) (bpe-table-byte->id tbl)
          (bpe-table-ma tbl) (bpe-table-mb tbl) (bpe-table-mr tbl) (bpe-table-mo tbl)
          (bpe-table-mmask tbl)
          (bpe-table-sp-bytes tbl) (bpe-table-sp-ids tbl) (bpe-table-sp-first tbl)))

(def (%snapshot-vec->bpe-table v)
  (%make-bpe-table-ex
    (vector-ref v 0) (vector-ref v 1) (vector-ref v 2)
    (vector-ref v 3) (vector-ref v 4) (vector-ref v 5)
    (vector-ref v 6) (vector-ref v 7) (vector-ref v 8)
    (vector-ref v 9) (vector-ref v 10)
    (vector-ref v 11) (vector-ref v 12) (vector-ref v 13) (vector-ref v 14)
    (vector-ref v 15)
    (vector-ref v 16) (vector-ref v 17) (vector-ref v 18)))

;; HuggingFace `tokenizer.json` loader via Gerbil stdlib `:std/encoding/json`
;; with fail-closed checksum-validated `.kbpe` binary snapshot cache.
(def (%load-hf-json-table path)
  (let ((cached (bpe-snapshot-cache-try-load path)))
    (if cached
      (%snapshot-vec->bpe-table cached)
      (let ((tbl (%parse-hf-json-table path)))
        (when tbl (bpe-snapshot-cache-save! path (%bpe-table->snapshot-vec tbl)))
        tbl))))

(def (%parse-hf-json-table path)
  (let* ((root  (host-storage-call-with-input-file path (lambda (p) (read-json p +json-read-opts+))))
         (model (and (hash-table? root) (hash-get root "model")))
         (vocab (and (hash-table? model) (hash-get model "vocab"))))
    (and (hash-table? vocab)
         (let* ((added  (or (hash-get root "added_tokens") '()))
                (merges (or (hash-get model "merges") '()))
                (max-id -1) (tot-raw 0) (tot-dec 0))
           (for-each (lambda (t)
                       (when (hash-table? t)
                         (let ((id (hash-get t "id")) (c (hash-get t "content")))
                           (when (and (fixnum? id) (fx>= id 0) (fx< id +vocab-cap+) (string? c))
                             (set! max-id (max max-id id))
                             (set! tot-dec (fx+ tot-dec (##u8vector-length (utf8-encode c))))))))
                     added)
           (hash-for-each (lambda (k id)
                            (when (and (string? k) (fixnum? id) (fx>= id 0) (fx< id +vocab-cap+))
                              (let ((bl (##u8vector-length (utf8-encode k))))
                                (set! max-id (max max-id id))
                                (set! tot-raw (fx+ tot-raw bl)) (set! tot-dec (fx+ tot-dec bl)))))
                          vocab)
           (let* ((cnt (fx+ max-id 1))
                  (raw-u8 (make-u8vector (max 1 tot-raw) 0)) (dec-u8 (make-u8vector (max 1 tot-dec) 0))
                  (raw-offs (make-u32vector cnt 0)) (raw-lens (make-u16vector cnt 0))
                  (dec-offs (make-u32vector cnt 0)) (dec-lens (make-u16vector cnt 0))
                  (vht (make-u32vector +vocab-ht-size+ +still-hash-empty+))
                  (sp-first (make-u8vector 256 0)) (sp-list '()) (nsp 0)
                  (rd 0) (dd 0) (eos-id -1) (eos-prio 0))
             (for-each
               (lambda (t)
                 (when (and (hash-table? t) (fx< nsp +max-specials+))
                   (let ((id (hash-get t "id")) (c (hash-get t "content")))
                     (when (and (fixnum? id) (fx>= id 0) (fx< id cnt) (string? c))
                       (let* ((bv (utf8-encode c)) (cl (##u8vector-length bv)))
                         (when (fx> cl 0)
                           (subu8vector-move! bv 0 cl dec-u8 dd)
                           (##u8vector-set! sp-first (##u8vector-ref bv 0) 1))
                         (##u32vector-set! dec-offs id dd) (##u16vector-set! dec-lens id cl)
                         (set! dd (fx+ dd cl)) (set! sp-list (cons (cons bv id) sp-list)) (set! nsp (fx+ nsp 1))
                         (let ((pr (%eos-priority c)))
                           (when (fx> pr eos-prio) (set! eos-id id) (set! eos-prio pr))))))))
               added)
             (hash-for-each
               (lambda (k id)
                 (when (and (string? k) (fixnum? id) (fx>= id 0) (fx< id cnt))
                   (let* ((kb (utf8-encode k)) (kl (##u8vector-length kb)))
                     (when (fx> kl 0) (subu8vector-move! kb 0 kl raw-u8 rd))
                     (##u32vector-set! raw-offs id rd) (##u16vector-set! raw-lens id kl)
                     (still-vocab-put! vht +vocab-ht-mask+ raw-u8 raw-offs raw-lens id rd kl #t)
                     (let ((dl (decode-byte-level-into! raw-u8 rd kl dec-u8 dd)))
                       (##u32vector-set! dec-offs id dd) (##u16vector-set! dec-lens id dl)
                       (set! rd (fx+ rd kl)) (set! dd (fx+ dd dl))))))
               vocab)
             (let* ((mcap (next-pow2 (fx* (length merges) 2) 1048576)) (mmask (fx- mcap 1))
                    (ma (make-u32vector mcap 0)) (mb (make-u32vector mcap 0))
                    (mr (make-u32vector mcap +still-hash-empty+)) (mo (make-u32vector mcap 0)))
               (let lp ((xs merges) (r 0))
                 (when (pair? xs)
                   (let-values (((sa sb)
                                 (match (car xs)
                                   ([a b] (values a b))
                                   ((? string? s)
                                    (let ((sp (let scan ((i 0))
                                                (and (fx< i (string-length s))
                                                     (if (char=? (string-ref s i) #\space) i (scan (fx+ i 1)))))))
                                      (if sp (values (substring s 0 sp) (substring s (fx+ sp 1) (string-length s)))
                                        (values #f #f))))
                                   (_ (values #f #f)))))
                     (when (and (string? sa) (string? sb))
                       (let* ((ab (utf8-encode sa)) (bb (utf8-encode sb)) (mbv (utf8-encode (string-append sa sb)))
                              (ida (still-vocab-get vht +vocab-ht-mask+ raw-u8 raw-offs raw-lens ab 0 (##u8vector-length ab)))
                              (idb (and (fx>= ida 0) (still-vocab-get vht +vocab-ht-mask+ raw-u8 raw-offs raw-lens bb 0 (##u8vector-length bb))))
                              (idm (and idb (fx>= idb 0) (still-vocab-get vht +vocab-ht-mask+ raw-u8 raw-offs raw-lens mbv 0 (##u8vector-length mbv)))))
                         (when (and idm (fx>= idm 0)) (still-merge-put! ma mb mr mo mmask ida idb r idm)))))
                   (lp (cdr xs) (fx+ r 1))))
               (let-values (((sp-bytes sp-ids) (%pack-specials sp-list)))
                 (%make-bpe-table-ex
                   cnt (if (and (fx= eos-prio 0) (fx> cnt 0) (fx>= eos-id cnt)) (fx- cnt 1) eos-id) #f
                   raw-u8 raw-offs raw-lens dec-u8 dec-offs dec-lens
                   vht (%build-byte->id vht raw-u8 raw-offs raw-lens)
                   ma mb mr mo mmask sp-bytes sp-ids sp-first))))))))

(def *synthetic-bpe-table*
  (delay
    (let* ((cnt 268) (raw-u8 (make-u8vector 2048 0)) (dec-u8 (make-u8vector 2048 0))
           (raw-offs (make-u32vector cnt 0)) (raw-lens (make-u16vector cnt 0))
           (dec-offs (make-u32vector cnt 0)) (dec-lens (make-u16vector cnt 0))
           (vht (make-u32vector +vocab-ht-size+ +still-hash-empty+))
           (ma (make-u32vector 1024 0)) (mb (make-u32vector 1024 0))
           (mr (make-u32vector 1024 +still-hash-empty+)) (mo (make-u32vector 1024 0))
           (sp-first (make-u8vector 256 0)) (sp-list '()) (rd 0) (dd 0))
      (def (reg-tok! id bv)
        (let ((n (##u8vector-length bv)))
          (subu8vector-move! bv 0 n raw-u8 rd)
          (##u32vector-set! raw-offs id rd) (##u16vector-set! raw-lens id n)
          (still-vocab-put! vht +vocab-ht-mask+ raw-u8 raw-offs raw-lens id rd n #t)
          (let ((dl (decode-byte-level-into! raw-u8 rd n dec-u8 dd)))
            (##u32vector-set! dec-offs id dd) (##u16vector-set! dec-lens id dl)
            (set! rd (fx+ rd n)) (set! dd (fx+ dd dl)))))
      (do ((b 0 (fx+ b 1))) ((fx= b 256)) (reg-tok! b (##vector-ref *gpt2-byte->utf8* b)))
      (for-each (lambda (p) (reg-tok! (car p) (utf8-encode (cdr p))))
                '((256 . "th") (257 . "the") (258 . "an") (259 . "in")))
      (for-each (lambda (m)
                  (let* ((ab (utf8-encode (car m))) (bb (utf8-encode (cadr m)))
                         (mbv (utf8-encode (string-append (car m) (cadr m))))
                         (ida (still-vocab-get vht +vocab-ht-mask+ raw-u8 raw-offs raw-lens ab 0 (##u8vector-length ab)))
                         (idb (still-vocab-get vht +vocab-ht-mask+ raw-u8 raw-offs raw-lens bb 0 (##u8vector-length bb)))
                         (idm (still-vocab-get vht +vocab-ht-mask+ raw-u8 raw-offs raw-lens mbv 0 (##u8vector-length mbv))))
                    (still-merge-put! ma mb mr mo 1023 ida idb (caddr m) idm)))
                '(("t" "h" 0) ("th" "e" 1) ("a" "n" 2) ("i" "n" 3)))
      (for-each (lambda (p)
                  (let ((bv (utf8-encode (cdr p))))
                    (##u8vector-set! sp-first (##u8vector-ref bv 0) 1)
                    (set! sp-list (cons (cons bv (car p)) sp-list))
                    (reg-tok! (car p) bv)))
                '((260 . "<|im_end|>") (261 . "[INST]") (262 . "[/INST]") (263 . "<s>")
                  (264 . "</s>") (265 . "<|im_start|>") (266 . "[BOS]") (267 . "[EOS]")))
      (let-values (((sp-bytes sp-ids) (%pack-specials sp-list)))
        (%make-bpe-table-ex
          cnt 260 #f raw-u8 raw-offs raw-lens dec-u8 dec-offs dec-lens
          vht (%build-byte->id vht raw-u8 raw-offs raw-lens)
          ma mb mr mo 1023 sp-bytes sp-ids sp-first)))))
