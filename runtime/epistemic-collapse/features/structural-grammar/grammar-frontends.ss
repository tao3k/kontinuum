;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: Runtime.Decode.Features.StructuralGrammar
;;; Feature:   `gerbil-parser` Native Meta-Grammar & Incremental CST R0 Frontends
;;;            Re-exports the lightweight pure R1 compiler frontend
;;;            (`grammar-compiler-frontend.ss`) and layers the native
;;;            `gerbil-parser` incremental CST -> Six-Guard R0 receipt bridge.
;;;
;;; Strictly pure Gerbil Scheme: ZERO C/FFI, ZERO serving imports, ZERO `Any`.

(import (only-in :clan/poo/object .def)
        (only-in :gerbil-parser/graph-support/edit utf8-byte-slice)
        (only-in :gerbil-parser/src/runtime/machine parser-machine? parser-machine-grammar-digest)
        (only-in :gerbil-parser/src/runtime/incremental/session make-incremental-session)
        (only-in :gerbil-parser/src/runtime/incremental/driver parse-incremental-session)
        (only-in :gerbil-parser/src/runtime/incremental/support make-edit apply-edit)
        :tao3k/kontinuum/std/contracts/objects
        "types.ss"
        "registry.ss"
        "engine.ss"
        "grammar-compiler-frontend.ss"
        :std/sync/atomic)

(export
  (import: "grammar-compiler-frontend.ss")
  ;; Native `gerbil-parser` Incremental CST -> Six-Guard `R0` Receipt Bridges (Prefix + Suffix)
  derive-incremental-r0-cst-receipt
  derive-incremental-r0-cst-spans
  GerbilParserR1R0Frontends.)

(def (%grammar-frontends-record-fault-mv-empty5! _e)
  (atomic-fxbox-fetch-add! *grammar-frontends-fault-count* 1 (memory-order relaxed))
  (values #f #f #f "" ""))

;; ============================================================================
;; 3. Native `gerbil-parser` Incremental CST -> Six-Guard `R0` Receipt Bridge
;; ============================================================================

(def (%build-verified-r0-receipt (span-str : :string)
                                 (cone-id : :string)
                                 (g-dig : :string)
                                 (src-dig : :string)
                                 (pinned-snapshot : grammar-turn-snapshot)
                                 bpe-codec
                                 (world-epoch : :fixnum)
                                 (policy-epoch : :fixnum)
                                 (asp-gen : :fixnum)
                                 (sealed-vt : :fixnum)
                                 (sealed-kt : :fixnum)
                                 (from-0ulp? : :boolean))
  (let ((toks-lst (if (fx> (string-length span-str) 0)
                    (verify-bpe-roundtrip-forced-chain span-str bpe-codec)
                    '())))
    (if (null? toks-lst)
      #f
      (let* ((nt (length toks-lst))
             (sv (make-s32vector nt 0)))
        (let lp ((xs toks-lst) (i 0))
          (when (pair? xs)
            (s32vector-set! sv i (:- (car xs) :fixnum))
            (lp (cdr xs) (fx+ i 1))))
        (make-cst-r0-reuse-receipt
          cone-id
          g-dig
          src-dig
          (eq? (grammar-turn-snapshot-promotion-stage pinned-snapshot) 'r1-hard-certified)
          #t
          from-0ulp?
          world-epoch
          policy-epoch
          asp-gen
          sealed-vt
          sealed-kt
          sv)))))

(def (derive-incremental-r0-cst-spans parser-mach
                                      (prev-source : :string)
                                      (edit-start-byte : :fixnum)
                                      (edit-delete-len : :fixnum)
                                      (edit-inserted : :string)
                                      (pinned-snapshot : grammar-turn-snapshot)
                                      bpe-codec
                                      (cone-id : :string)
                                      world-epoch:  (world-epoch : :fixnum := 1)
                                      policy-epoch: (policy-epoch : :fixnum := 1)
                                      asp-gen:      (asp-gen : :fixnum := 1)
                                      sealed-vt:    (sealed-vt : :fixnum := 100)
                                      sealed-kt:    (sealed-kt : :fixnum := 100)
                                      from-0ulp?:   (from-0ulp? : :boolean := #t))
  (if (or (not (parser-machine? parser-mach))
          (not (BpeCodecIface? bpe-codec))
          (fx<= (string-length prev-source) 0)
          (fx< edit-start-byte 0)
          (fx< edit-delete-len 0))
    (values #f #f #f "" "")
    (with-catch
      %grammar-frontends-record-fault-mv-empty5!
      (lambda ()
        (let* ((sess0     (make-incremental-session parser-mach prev-source))
               (ed        (make-edit edit-start-byte edit-delete-len edit-inserted))
               (new-s     (apply-edit prev-source ed))
               (new-bytes (string->utf8 new-s))
               (new-n     (u8vector-length new-bytes)))
          (let-values (((_sess1 inc-rcpt) (parse-incremental-session sess0 ed)))
            (let* ((get-fx    (lambda (k) (let ((p (assq k inc-rcpt))) (if (and p (fixnum? (cdr p))) (cdr p) 0))))
                   (get-str   (lambda (k) (let ((p (assq k inc-rcpt))) (if (and p (string? (cdr p))) (cdr p) ""))))
                   (reused-n  (get-fx 'reusedTokenCount))
                   (conv-n    (get-fx 'convergedSuffixTokenCount))
                   (reloc-n   (get-fx 'relocatedSuffixTokenCount))
                   (relex-s   (get-fx 'relexStartByte))
                   (relex-e   (get-fx 'relexStopByte))
                   (relex-cnt (get-fx 'relexedByteCount))
                   (g-dig     (get-str 'grammarDigest))
                   (src-dig   (get-str 'sourceDigest))
                   (pfx-edge  (if (and (fx> reused-n 0) (fx> relex-s 0))
                                (fxmin relex-s edit-start-byte)
                                edit-start-byte))
                   (pfx-len   (fxmax 0 (fxmin pfx-edge new-n)))
                   (prefix    (if (and (fx> (string-length src-dig) 0) (fx> pfx-len 0))
                                (utf8-byte-slice new-bytes 0 pfx-len)
                                ""))
                   (sfx-edge  (if (and (fx> relex-cnt 0) (fx< (fx+ relex-s relex-cnt) relex-e))
                                (fx+ relex-s relex-cnt)
                                relex-e))
                   (sfx-start (fxmax pfx-len (fxmin sfx-edge new-n)))
                   (suffix    (if (and (or (fx> conv-n 0) (fx> reloc-n 0)) (fx< sfx-start new-n))
                                (utf8-byte-slice new-bytes sfx-start new-n)
                                ""))
                   (pfx-rcpt  (and (fx> (string-length prefix) 0)
                                   (%build-verified-r0-receipt
                                     prefix cone-id g-dig src-dig pinned-snapshot bpe-codec
                                     world-epoch policy-epoch asp-gen sealed-vt sealed-kt from-0ulp?)))
                   (sfx-rcpt  (and (fx> (string-length suffix) 0)
                                   (%build-verified-r0-receipt
                                     suffix (string-append cone-id ":suffix") g-dig src-dig pinned-snapshot bpe-codec
                                     world-epoch policy-epoch asp-gen sealed-vt sealed-kt from-0ulp?))))
              (values pfx-rcpt sfx-rcpt inc-rcpt prefix suffix))))))))

(def (derive-incremental-r0-cst-receipt parser-mach
                                        (prev-source : :string)
                                        (edit-start-byte : :fixnum)
                                        (edit-delete-len : :fixnum)
                                        (edit-inserted : :string)
                                        (pinned-snapshot : grammar-turn-snapshot)
                                        bpe-codec
                                        (cone-id : :string)
                                        world-epoch:  (world-epoch : :fixnum := 1)
                                        policy-epoch: (policy-epoch : :fixnum := 1)
                                        asp-gen:      (asp-gen : :fixnum := 1)
                                        sealed-vt:    (sealed-vt : :fixnum := 100)
                                        sealed-kt:    (sealed-kt : :fixnum := 100)
                                        from-0ulp?:   (from-0ulp? : :boolean := #t))
  (let-values (((pfx _sfx inc pfx-s _sfx-s)
                (derive-incremental-r0-cst-spans
                  parser-mach prev-source edit-start-byte edit-delete-len edit-inserted
                  pinned-snapshot bpe-codec cone-id
                  world-epoch: world-epoch policy-epoch: policy-epoch asp-gen: asp-gen
                  sealed-vt: sealed-vt sealed-kt: sealed-kt from-0ulp?: from-0ulp?)))
    (values pfx inc pfx-s)))

(.def (GerbilParserR1R0Frontends. self [AlgorithmEngineBase.])
  feature-name:        'structural-grammar-gerbil-parser-frontends
  implementation-name: 'antlr4-isobnf-stdlib-json-schema-and-incremental-cst-r0-frontends
  zero-ulp-exact?:     #t
  antlr4->ir:          antlr4-source->grammar-ir
  compile-antlr4!:     compile-antlr4-r1-grammar!
  iso-bnf->ir:         iso-bnf-source->grammar-ir
  compile-iso-bnf!:    compile-iso-bnf-r1-grammar!
  compile-json-schema!: compile-json-schema-r1-grammar!
  compile-json-template!: compile-json-template-r1-grammar!
  derive-r0-receipt:   derive-incremental-r0-cst-receipt
  derive-r0-spans:     derive-incremental-r0-cst-spans)
