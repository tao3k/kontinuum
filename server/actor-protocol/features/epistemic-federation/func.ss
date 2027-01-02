;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure Functional Binary Codecs & Tier-0 Proof Verifiers for
;;; `(actor-protocol +epistemic-federation)`.
;;; Strictly ZERO C/FFI, ZERO OS mutexes, `< 200 LOC`.

(import (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 u8-ref-u16-le u8-ref-u32-le u8-ref-u64-le
                 u8-put-u16-le! u8-put-u32-le! u8-put-u64-le!)
        (only-in :tao3k/kontinuum/std/ops/hash-ops
                 fnv64-u8vector-range)
        "./types.ss")

(export
  +ep-tail-journal-magic+
  +edvm-env-magic+
  +edvm-env-hdr-bytes+
  +edvm-ascent-proof-magic+
  epistemic-sort->u8
  u8->epistemic-sort
  epistemic-encoding->u32
  u32->epistemic-encoding
  pack-epistemic-tail-journal
  unpack-epistemic-tail-journal
  compute-edvm-keyed-mac
  build-ascent-tier0-proof-bytes
  verify-ascent-tier0-proof-bytes?
  pack-bucket1-epistemic-cartridge
  unpack-bucket1-epistemic-cartridge)

(declare (block) (standard-bindings) (extended-bindings))

(def +ep-tail-journal-magic+   #x4A54454B) ; 'KETJ'
(def +edvm-env-magic+          #x4544564D) ; 'EDVM'
(def +edvm-env-hdr-bytes+      64)
(def +edvm-ascent-proof-magic+ #x50415341) ; 'ASAP' (Ascent Proof closure)

(def (epistemic-sort->u8 (s : :symbol)) => :fixnum
  (cond ((eq? s 'universal) 1) ((eq? s 'isomorphic) 2) (else 0)))

(def (u8->epistemic-sort (b : :fixnum)) => :symbol
  (cond ((fx= b 1) 'universal) ((fx= b 2) 'isomorphic) (else 'unknown)))

(def (epistemic-encoding->u32 (enc : :symbol)) => :fixnum
  (cond
    ((eq? enc 'canonical-utf8-ast-proof) 0)
    ((eq? enc 'raw-token-or-kv) 1)
    ((eq? enc 'quaternary-cut-slab) 2)
    (else 99)))

(def (u32->epistemic-encoding (v : :fixnum)) => :symbol
  (cond
    ((fx= v 0) 'canonical-utf8-ast-proof)
    ((fx= v 1) 'raw-token-or-kv)
    ((fx= v 2) 'quaternary-cut-slab)
    (else 'unknown)))

;; Compact `Bucket-3` Ping-Pong tail-token & tombstone journal (`48 + 4*k` bytes).
(def (pack-epistemic-tail-journal (j : epistemic-tail-journal)) => :u8vector
  (using (tj j :- epistemic-tail-journal)
    (let* ((ntok (length tj.tail-tokens))
           (buf  (make-u8vector (fx+ 48 (fx* ntok 4)) 0)))
      (u8-put-u32-le! buf 0  +ep-tail-journal-magic+)
      (u8-put-u32-le! buf 4  tj.cut-pos)
      (u8-put-u32-le! buf 8  tj.snap-dred-epoch)
      (u8-put-u32-le! buf 12 tj.tomb-dred-epoch)
      (u8-put-u64-le! buf 16 tj.weight-merkle-lo)
      (u8-put-u32-le! buf 24 tj.layout-digest-u32)
      (u8-put-u32-le! buf 28 ntok)
      (u8-put-u64-le! buf 32 tj.merkle-spine-lo)
      (u8-put-u64-le! buf 40 tj.commit-gen)
      (let lp ((xs tj.tail-tokens) (i 0))
        (when (pair? xs)
          (u8-put-u32-le! buf (fx+ 48 (fx* i 4)) (:- (car xs) :fixnum))
          (lp (cdr xs) (fx+ i 1))))
      buf)))

(def (unpack-epistemic-tail-journal (buf : :u8vector))
  (if (fx< (u8vector-length buf) 48)
    #f
    (let ((magic (u8-ref-u32-le buf 0))
          (ntok  (u8-ref-u32-le buf 28)))
      (if (or (not (= magic +ep-tail-journal-magic+))
              (fx< ntok 0) (fx> ntok 256)
              (not (fx= (fx+ 48 (fx* ntok 4)) (u8vector-length buf))))
        #f
        (let ((toks (let lp ((i 0) (acc '()))
                      (if (fx>= i ntok)
                        (:- (reverse acc) :list)
                        (lp (fx+ i 1) (cons (u8-ref-u32-le buf (fx+ 48 (fx* i 4))) acc))))))
          (make-epistemic-tail-journal
            (u8-ref-u32-le buf 4)
            toks
            (u8-ref-u32-le buf 8)
            (u8-ref-u32-le buf 12)
            (u8-ref-u64-le buf 16)
            (u8-ref-u32-le buf 24)
            (u8-ref-u64-le buf 32)
            (u8-ref-u64-le buf 40)))))))

;; Deterministic keyed MAC over `key || hdr[0..48) || payload`.
(def (compute-edvm-keyed-mac (hmac-key : :integer) (frame-u8 : :u8vector) (pay-len : :fixnum)) => :integer
  (let* ((tmp (make-u8vector (fx+ 56 pay-len) 0)))
    (u8-put-u64-le! tmp 0 hmac-key)
    (subu8vector-move! frame-u8 0 48 tmp 8)
    (when (fx> pay-len 0)
      (subu8vector-move! frame-u8 +edvm-env-hdr-bytes+ (fx+ +edvm-env-hdr-bytes+ pay-len) tmp 56))
    (:- (fnv64-u8vector-range tmp 0 (u8vector-length tmp)) :integer)))

;; Construct a self-contained deterministic `Tier-0` `:gerbil-ascent` proof closure binding
;; `(prompt-utf8, lemma-utf8, spec-digest, derivation-rule-utf8)` with exact FNV-1a-64 seal.
(def (build-ascent-tier0-proof-bytes
       (prompt-utf8 : :string) (lemma-utf8 : :string)
       (spec-digest-u32 : :integer) (rule-utf8 : :string)) => :u8vector
  (let* ((pb   (string->utf8 prompt-utf8))
         (lb   (string->utf8 lemma-utf8))
         (rb   (string->utf8 rule-utf8))
         (rlen (u8vector-length rb))
         (pre  (make-u8vector (fx+ 12 (fx+ (u8vector-length pb) (fx+ (u8vector-length lb) rlen))) 0)))
    (u8-put-u32-le! pre 0 +edvm-ascent-proof-magic+)
    (u8-put-u32-le! pre 4 spec-digest-u32)
    (u8-put-u32-le! pre 8 rlen)
    (subu8vector-move! pb 0 (u8vector-length pb) pre 12)
    (subu8vector-move! lb 0 (u8vector-length lb) pre (fx+ 12 (u8vector-length pb)))
    (subu8vector-move! rb 0 rlen pre (fx+ 12 (fx+ (u8vector-length pb) (u8vector-length lb))))
    (let* ((seal (fnv64-u8vector-range pre 0 (u8vector-length pre)))
           (out  (make-u8vector (fx+ 20 rlen) 0)))
      (u8-put-u32-le! out 0  +edvm-ascent-proof-magic+)
      (u8-put-u32-le! out 4  spec-digest-u32)
      (u8-put-u32-le! out 8  rlen)
      (u8-put-u64-le! out 12 seal)
      (when (fx> rlen 0) (subu8vector-move! rb 0 rlen out 20))
      out)))

(def (verify-ascent-tier0-proof-bytes?
       (prompt-utf8 : :string) (lemma-utf8 : :string) (proof-u8 : :u8vector)) => :boolean
  (if (fx< (u8vector-length proof-u8) 20)
    #f
    (let ((magic (u8-ref-u32-le proof-u8 0))
          (sdig  (u8-ref-u32-le proof-u8 4))
          (rlen  (u8-ref-u32-le proof-u8 8))
          (seal  (u8-ref-u64-le proof-u8 12)))
      (if (or (not (= magic +edvm-ascent-proof-magic+))
              (fx< rlen 0)
              (not (fx= (fx+ 20 rlen) (u8vector-length proof-u8))))
        #f
        (let* ((pb  (string->utf8 prompt-utf8))
               (lb  (string->utf8 lemma-utf8))
               (pre (make-u8vector (fx+ 12 (fx+ (u8vector-length pb) (fx+ (u8vector-length lb) rlen))) 0)))
          (u8-put-u32-le! pre 0 +edvm-ascent-proof-magic+)
          (u8-put-u32-le! pre 4 sdig)
          (u8-put-u32-le! pre 8 rlen)
          (subu8vector-move! pb 0 (u8vector-length pb) pre 12)
          (subu8vector-move! lb 0 (u8vector-length lb) pre (fx+ 12 (u8vector-length pb)))
          (when (fx> rlen 0)
            (subu8vector-move! proof-u8 20 (fx+ 20 rlen) pre
                               (fx+ 12 (fx+ (u8vector-length pb) (u8vector-length lb)))))
          (if (= seal (fnv64-u8vector-range pre 0 (u8vector-length pre))) #t #f))))))

;; Pack exact `64B` `EDVM` Universal Envelope + UTF-8 `ThoughtGraphAST` / Ascent payload.
(def (pack-bucket1-epistemic-cartridge
       (c : epistemic-bucket1-cartridge) (hmac-key : :integer)) => :u8vector
  (using (ec c :- epistemic-bucket1-cartridge)
    (let* ((pb    (string->utf8 ec.prompt-utf8))
           (lb    (string->utf8 ec.lemma-utf8))
           (pl    (u8vector-length pb))
           (ll    (u8vector-length lb))
           (al    (u8vector-length ec.ascent-proof-u8))
           (pay-l (fx+ 12 (fx+ pl (fx+ ll al))))
           (frame (make-u8vector (fx+ +edvm-env-hdr-bytes+ pay-l) 0)))
      (u8-put-u32-le! frame 0  +edvm-env-magic+)
      (u8-put-u16-le! frame 4  1)
      (u8vector-set!  frame 6  (epistemic-sort->u8 ec.envelope-sort))
      (u8vector-set!  frame 7  1)
      (u8-put-u32-le! frame 8  (epistemic-encoding->u32 ec.encoding))
      (u8-put-u32-le! frame 12 pay-l)
      (u8-put-u64-le! frame 16 ec.weight-merkle-lo)
      (u8-put-u32-le! frame 24 ec.layout-digest-u32)
      (u8-put-u32-le! frame 28 ec.vocab-digest-u32)
      (u8-put-u64-le! frame 32 ec.epoch-gen)
      (u8-put-u32-le! frame 40 ec.claimed-risk-mnats)
      (u8vector-set!  frame 44 (if ec.has-tier0-ascent? 1 0))
      (u8vector-set!  frame 45 0)
      (u8-put-u16-le! frame 46 0)
      (u8-put-u64-le! frame 56 ec.lineage-cone-mask)
      (u8-put-u32-le! frame 64 pl)
      (u8-put-u32-le! frame 68 ll)
      (u8-put-u32-le! frame 72 al)
      (when (fx> pl 0) (subu8vector-move! pb 0 pl frame 76))
      (when (fx> ll 0) (subu8vector-move! lb 0 ll frame (fx+ 76 pl)))
      (when (fx> al 0) (subu8vector-move! ec.ascent-proof-u8 0 al frame (fx+ 76 (fx+ pl ll))))
      (let ((mac (compute-edvm-keyed-mac hmac-key frame pay-l)))
        (u8-put-u64-le! frame 48 mac))
      frame)))

(def (unpack-bucket1-epistemic-cartridge (frame : :u8vector) (hmac-key : :integer))
  (if (fx< (u8vector-length frame) (fx+ +edvm-env-hdr-bytes+ 12))
    (values #f #f)
    (let* ((magic (u8-ref-u32-le frame 0))
           (pay-l (u8-ref-u32-le frame 12)))
      (if (or (not (= magic +edvm-env-magic+))
              (fx< pay-l 12)
              (not (fx= (fx+ +edvm-env-hdr-bytes+ pay-l) (u8vector-length frame))))
        (values #f #f)
        (let* ((pl (u8-ref-u32-le frame 64))
               (ll (u8-ref-u32-le frame 68))
               (al (u8-ref-u32-le frame 72)))
          (if (not (fx= (fx+ 12 (fx+ pl (fx+ ll al))) pay-l))
            (values #f #f)
            (let* ((stored-mac (u8-ref-u64-le frame 48))
                   (calc-mac   (compute-edvm-keyed-mac hmac-key frame pay-l))
                   (mac-ok?    (if (= stored-mac calc-mac) #t #f))
                   (p-str      (if (fx> pl 0) (utf8->string (subu8vector frame 76 (fx+ 76 pl))) ""))
                   (l-str      (if (fx> ll 0) (utf8->string (subu8vector frame (fx+ 76 pl) (fx+ 76 (fx+ pl ll)))) ""))
                   (a-u8       (if (fx> al 0) (subu8vector frame (fx+ 76 (fx+ pl ll)) (fx+ 76 (fx+ pl (fx+ ll al)))) (make-u8vector 0)))
                   (cart       (make-epistemic-bucket1-cartridge
                                 (u8->epistemic-sort (u8vector-ref frame 6))
                                 (u32->epistemic-encoding (u8-ref-u32-le frame 8))
                                 (u8-ref-u64-le frame 16)
                                 (u8-ref-u32-le frame 24)
                                 (u8-ref-u32-le frame 28)
                                 (u8-ref-u64-le frame 32)
                                 (u8-ref-u32-le frame 40)
                                 (not (fx= (u8vector-ref frame 44) 0))
                                 stored-mac
                                 (u8-ref-u64-le frame 56)
                                 p-str l-str a-u8)))
              (values cart mac-ok?))))))))
