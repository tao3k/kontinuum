;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Staged `:std/encoding/json` OpenAI JSON & SSE Wire Codec (ADR-0200 Wave-14)
;;; (`server/http-plane/epistemic-wire-codec.ss`).
;;;
;;; Uses Gerbil's standard `:std/encoding/json` (`json->u8vector`) + `:std/list/walist`
;;; as the SOLE source of truth for the OpenAI `chat.completion`, `text_completion`,
;;; and 3-frame SSE schemas (ZERO raw JSON strings in Scheme source!).
;;;
;;; At module load time, each declarative Scheme schema is serialized ONCE through
;;; `:std/encoding/json` and partially evaluated into an immutable `still` byte-plan
;;; vector. At request time, L0 short-circuit hits splice only the dynamic scalars
;;; straight into a `u8vector` (or caller-owned immortal `still` scratch buffer ->
;;; `0 B/op`, `0` hash-tables, `0` alists, `0` intermediate strings).
;;;
;;; Strictly ZERO direct C/FFI imports; preserves the sealed 5-route HTTP contract.

(import :std/encoding/json
        :std/list/walist)

(export
  make-epistemic-wire-scratch-u8
  build-epistemic-short-circuit-openai-walist
  wire-fixnum-byte-len
  wire-json-escaped-byte-len
  wire-write-fixnum-u8!
  wire-write-json-escaped-u8!
  encode-epistemic-short-circuit-json-into!
  encode-epistemic-short-circuit-json-u8
  encode-epistemic-short-circuit-sse-into!
  encode-epistemic-short-circuit-sse-u8)

;; Declarative Scheme `walist` OpenAI payload (`0` hash-tables, directly serializable
;; via `:std/encoding/json` `json->u8vector`).
(def (build-epistemic-short-circuit-openai-walist (req-id : :string)
                                                  (model-name : :string)
                                                  (is-chat? : :boolean)
                                                  (answer-text : :string)
                                                  (created-s : :fixnum)
                                                  (dram-avoided : :fixnum := 20000000)
                                                  (slot : :fixnum := -1)
                                                  (graduated? : :boolean := #t)
                                                  (world-epoch : :fixnum := 1)
                                                  (slab-gen : :fixnum := 0))
  (let ((choice (if is-chat?
                  (walist
                    `(("index" . 0)
                      ("message" . ,(walist `(("role" . "assistant")
                                              ("content" . ,answer-text))))
                      ("finish_reason" . "stop")))
                  (walist
                    `(("index" . 0)
                      ("text" . ,answer-text)
                      ("finish_reason" . "stop"))))))
    (walist
      `(("id" . ,req-id)
        ("object" . ,(if is-chat? "chat.completion" "text_completion"))
        ("created" . ,created-s)
        ("model" . ,model-name)
        ("choices" . ,(list choice))
        ("usage" . ,(walist '(("prompt_tokens" . 0)
                              ("completion_tokens" . 0)
                              ("total_tokens" . 0))))
        ("kontinuum"
         . ,(walist
              `(("post_bandwidth_short_circuit" . #t)
                ("tier" . "l0-short-circuit")
                ("gpu_invoked" . #f)
                ("dram_bytes_avoided" . ,dram-avoided)
                ("tlb_slot" . ,slot)
                ("graduated" . ,graduated?)
                ("world_epoch" . ,world-epoch)
                ("slab_generation" . ,slab-gen))))))))

;; Declarative Scheme `walist` templates for OpenAI 2-chunk SSE stream.
(def (%build-sse-delta-walist req-id model-name is-chat? answer-text created-s)
  (let ((choice (if is-chat?
                  (walist
                    `(("index" . 0)
                      ("delta" . ,(walist `(("content" . ,answer-text))))
                      ("finish_reason" . ,(void))))
                  (walist
                    `(("index" . 0)
                      ("text" . ,answer-text)
                      ("finish_reason" . ,(void)))))))
    (walist
      `(("id" . ,req-id)
        ("object" . ,(if is-chat? "chat.completion.chunk" "text_completion"))
        ("created" . ,created-s)
        ("model" . ,model-name)
        ("choices" . ,(list choice))))))

(def (%build-sse-meta-walist req-id model-name is-chat? created-s
                             dram-avoided slot graduated? world-epoch slab-gen)
  (let ((choice (if is-chat?
                  (walist `(("index" . 0)
                            ("delta" . ,(walist '()))
                            ("finish_reason" . "stop")))
                  (walist `(("index" . 0)
                            ("text" . "")
                            ("finish_reason" . "stop"))))))
    (walist
      `(("id" . ,req-id)
        ("object" . ,(if is-chat? "chat.completion.chunk" "text_completion"))
        ("created" . ,created-s)
        ("model" . ,model-name)
        ("choices" . ,(list choice))
        ("usage" . ,(walist '(("prompt_tokens" . 0)
                              ("completion_tokens" . 0)
                              ("total_tokens" . 0))))
        ("kontinuum"
         . ,(walist
              `(("post_bandwidth_short_circuit" . #t)
                ("tier" . "l0-short-circuit")
                ("gpu_invoked" . #f)
                ("dram_bytes_avoided" . ,dram-avoided)
                ("tlb_slot" . ,slot)
                ("graduated" . ,graduated?)
                ("world_epoch" . ,world-epoch)
                ("slab_generation" . ,slab-gen))))))))

;; Partial-evaluation compiler: splits a `:std/encoding/json`-generated `u8vector`
;; at sentinel tokens into a flat vector of alternating immortal `still` literal
;; `u8vector` slices and integer slot tags (`0..7`).
;; Slot tags: 0=id, 1=created, 2=model, 3=answer, 4=dram, 5=slot, 6=wep, 7=gen.
(def %slot-markers
  (list (cons (string->utf8 "__KONT_SLOT_ID__")     0)
        (cons (string->utf8 "900100001")            1)
        (cons (string->utf8 "__KONT_SLOT_MODEL__")  2)
        (cons (string->utf8 "__KONT_SLOT_ANSWER__") 3)
        (cons (string->utf8 "900100002")            4)
        (cons (string->utf8 "900100003")            5)
        (cons (string->utf8 "900100004")            6)
        (cons (string->utf8 "900100005")            7)))

(def (%u8-match-at? (hay : :u8vector) (pos : :fixnum) (pat : :u8vector)) => :boolean
  (let ((hlen (u8vector-length hay))
        (plen (u8vector-length pat)))
    (and (fx<= (fx+ pos plen) hlen)
         (let lp ((j 0))
           (cond ((fx>= j plen) #t)
                 ((fx= (u8vector-ref hay (fx+ pos j)) (u8vector-ref pat j)) (lp (fx+ j 1)))
                 (else #f))))))

(def (%still-slice (src : :u8vector) (lo : :fixnum) (hi : :fixnum)) => :u8vector
  (let* ((len (fx- hi lo))
         (out (##still-copy (make-u8vector len 0))))
    (when (fx> len 0)
      (##subu8vector-move! src lo hi out 0))
    out))

(def (%compile-u8-plan (raw : :u8vector)) => :vector
  (let ((n (u8vector-length raw)))
    (let lp ((i 0) (seg-start 0) (rev '()))
      (if (fx>= i n)
        (let ((final (if (fx< seg-start n)
                       (cons (%still-slice raw seg-start n) rev)
                       rev)))
          (list->vector (reverse final)))
        (let find ((ms %slot-markers))
          (cond
            ((null? ms) (lp (fx+ i 1) seg-start rev))
            ((%u8-match-at? raw i (caar ms))
             (let* ((pat  (caar ms))
                    (tag  (cdar ms))
                    (rev1 (if (fx< seg-start i)
                            (cons (%still-slice raw seg-start i) rev)
                            rev))
                    (nxt  (fx+ i (u8vector-length pat))))
               (lp nxt nxt (cons tag rev1))))
            (else (find (cdr ms)))))))))

(def (%compile-json-plan (is-chat? : :boolean) (graduated? : :boolean)) => :vector
  (%compile-u8-plan
    (json->u8vector
      (build-epistemic-short-circuit-openai-walist
        "__KONT_SLOT_ID__" "__KONT_SLOT_MODEL__" is-chat? "__KONT_SLOT_ANSWER__"
        900100001 900100002 900100003 graduated? 900100004 900100005))))

(def (%compile-sse-plan (is-chat? : :boolean) (graduated? : :boolean)) => :vector
  (let* ((c1 (json->u8vector
               (%build-sse-delta-walist
                 "__KONT_SLOT_ID__" "__KONT_SLOT_MODEL__" is-chat? "__KONT_SLOT_ANSWER__" 900100001)))
         (c2 (json->u8vector
               (%build-sse-meta-walist
                 "__KONT_SLOT_ID__" "__KONT_SLOT_MODEL__" is-chat? 900100001
                 900100002 900100003 graduated? 900100004 900100005)))
         (wire (u8vector-append
                 (string->utf8 "data: ") c1 (string->utf8 "\n\n")
                 (string->utf8 "data: ") c2 (string->utf8 "\n\n")
                 (string->utf8 "data: [DONE]\n\n"))))
    (%compile-u8-plan wire)))

;; Staged immortal `still` plans compiled ONCE at load time via `:std/encoding/json`.
(def %plan-json-chat-grad   (%compile-json-plan #t #t))
(def %plan-json-chat-prob   (%compile-json-plan #t #f))
(def %plan-json-text-grad   (%compile-json-plan #f #t))
(def %plan-json-text-prob   (%compile-json-plan #f #f))
(def %plan-sse-chat-grad    (%compile-sse-plan #t #t))
(def %plan-sse-chat-prob    (%compile-sse-plan #t #f))
(def %plan-sse-text-grad    (%compile-sse-plan #f #t))
(def %plan-sse-text-prob    (%compile-sse-plan #f #f))
(def %hex-digits            (##still-copy (string->utf8 "0123456789abcdef")))

;; Allocate a reusable immortal `still` byte buffer for zero-GC wire encoding.
(def (make-epistemic-wire-scratch-u8 (cap : :fixnum := 4096)) => :u8vector
  (##still-copy (make-u8vector (fxmax 256 cap) 0)))

;; Exact decimal ASCII length of a fixnum (`0` allocations).
(def (wire-fixnum-byte-len (n : :fixnum)) => :fixnum
  (cond
    ((##fx= n 0) 1)
    ((##fx< n 0)
     (let lp ((x (##fx- 0 n)) (len 1))
       (if (##fx< x 10) (##fx+ len 1) (lp (##fxquotient x 10) (##fx+ len 1)))))
    (else
     (let lp ((x n) (len 0))
       (if (##fx< x 10) (##fx+ len 1) (lp (##fxquotient x 10) (##fx+ len 1)))))))

;; Exact UTF-8 RFC-8259 JSON-escaped byte length of a string (`0` allocations).
(def (wire-json-escaped-byte-len (s : :string)) => :fixnum
  (let ((n (##string-length s)))
    (let lp ((i 0) (acc 0))
      (if (##fx>= i n)
        acc
        (let ((c (##char->integer (##string-ref s i))))
          (lp (##fx+ i 1)
              (##fx+ acc
                     (cond
                       ((and (##fx>= c 32) (##fx< c 128))
                        (if (or (##fx= c 34) (##fx= c 92)) 2 1))
                       ((##fx< c 32)
                        (if (or (##fx= c 8) (##fx= c 9) (##fx= c 10) (##fx= c 12) (##fx= c 13)) 2 6))
                       ((##fx< c #x800) 2)
                       ((##fx< c #x10000) 3)
                       (else 4)))))))))

;; Write decimal ASCII representation of fixnum `n` into `dst` at `pos` (`0` alloc).
(def (wire-write-fixnum-u8! (dst : :u8vector) (pos : :fixnum) (n : :fixnum)) => :fixnum
  (if (##fx= n 0)
    (begin (##u8vector-set! dst pos 48) (##fx+ pos 1))
    (let* ((neg? (##fx< n 0))
           (mag  (if neg? (##fx- 0 n) n))
           (dlen (let lp ((x mag) (k 0))
                   (if (##fx< x 10) (##fx+ k 1) (lp (##fxquotient x 10) (##fx+ k 1)))))
           (p0   (if neg? (begin (##u8vector-set! dst pos 45) (##fx+ pos 1)) pos))
           (end  (##fx+ p0 dlen)))
      (let lp ((x mag) (idx (##fx- end 1)))
        (##u8vector-set! dst idx (##fx+ 48 (##fxremainder x 10)))
        (when (##fx> idx p0) (lp (##fxquotient x 10) (##fx- idx 1))))
      end)))

;; Write RFC-8259 JSON-escaped UTF-8 bytes of `s` into `dst` at `pos` (`0` alloc).
(def (wire-write-json-escaped-u8! (dst : :u8vector) (pos : :fixnum) (s : :string)) => :fixnum
  (let ((n (##string-length s)))
    (let lp ((i 0) (p pos))
      (if (##fx>= i n)
        p
        (let ((c (##char->integer (##string-ref s i))))
          (cond
            ((and (##fx>= c 32) (##fx< c 128) (not (##fx= c 34)) (not (##fx= c 92)))
             (##u8vector-set! dst p c) (lp (##fx+ i 1) (##fx+ p 1)))
            ((##fx= c 34) (##u8vector-set! dst p 92) (##u8vector-set! dst (##fx+ p 1) 34) (lp (##fx+ i 1) (##fx+ p 2)))
            ((##fx= c 92) (##u8vector-set! dst p 92) (##u8vector-set! dst (##fx+ p 1) 92) (lp (##fx+ i 1) (##fx+ p 2)))
            ((##fx= c 10) (##u8vector-set! dst p 92) (##u8vector-set! dst (##fx+ p 1) 110) (lp (##fx+ i 1) (##fx+ p 2)))
            ((##fx= c 13) (##u8vector-set! dst p 92) (##u8vector-set! dst (##fx+ p 1) 114) (lp (##fx+ i 1) (##fx+ p 2)))
            ((##fx= c 9)  (##u8vector-set! dst p 92) (##u8vector-set! dst (##fx+ p 1) 116) (lp (##fx+ i 1) (##fx+ p 2)))
            ((##fx= c 8)  (##u8vector-set! dst p 92) (##u8vector-set! dst (##fx+ p 1) 98)  (lp (##fx+ i 1) (##fx+ p 2)))
            ((##fx= c 12) (##u8vector-set! dst p 92) (##u8vector-set! dst (##fx+ p 1) 102) (lp (##fx+ i 1) (##fx+ p 2)))
            ((##fx< c 32)
             (##u8vector-set! dst p 92) (##u8vector-set! dst (##fx+ p 1) 117)
             (##u8vector-set! dst (##fx+ p 2) 48) (##u8vector-set! dst (##fx+ p 3) 48)
             (##u8vector-set! dst (##fx+ p 4) (##u8vector-ref %hex-digits (##fxand (##fxarithmetic-shift-right c 4) 15)))
             (##u8vector-set! dst (##fx+ p 5) (##u8vector-ref %hex-digits (##fxand c 15)))
             (lp (##fx+ i 1) (##fx+ p 6)))
            ((##fx< c #x800)
             (##u8vector-set! dst p (##fxior #xC0 (##fxarithmetic-shift-right c 6)))
             (##u8vector-set! dst (##fx+ p 1) (##fxior #x80 (##fxand c #x3F)))
             (lp (##fx+ i 1) (##fx+ p 2)))
            ((##fx< c #x10000)
             (##u8vector-set! dst p (##fxior #xE0 (##fxarithmetic-shift-right c 12)))
             (##u8vector-set! dst (##fx+ p 1) (##fxior #x80 (##fxand (##fxarithmetic-shift-right c 6) #x3F)))
             (##u8vector-set! dst (##fx+ p 2) (##fxior #x80 (##fxand c #x3F)))
             (lp (##fx+ i 1) (##fx+ p 3)))
            (else
             (##u8vector-set! dst p (##fxior #xF0 (##fxarithmetic-shift-right c 18)))
             (##u8vector-set! dst (##fx+ p 1) (##fxior #x80 (##fxand (##fxarithmetic-shift-right c 12) #x3F)))
             (##u8vector-set! dst (##fx+ p 2) (##fxior #x80 (##fxand (##fxarithmetic-shift-right c 6) #x3F)))
             (##u8vector-set! dst (##fx+ p 3) (##fxior #x80 (##fxand c #x3F)))
             (lp (##fx+ i 1) (##fx+ p 4)))))))))

(def (%plan-exact-len (plan : :vector) id-l cr-l md-l ans-l dr-l sl-l wep-l gen-l) => :fixnum
  (let ((n (##vector-length plan)))
    (let lp ((i 0) (acc 0))
      (if (##fx>= i n)
        acc
        (let ((el (##vector-ref plan i)))
          (lp (##fx+ i 1)
              (##fx+ acc
                     (if (u8vector? el)
                       (##u8vector-length el)
                       (cond ((##fx= el 0) id-l) ((##fx= el 1) cr-l)
                             ((##fx= el 2) md-l) ((##fx= el 3) ans-l)
                             ((##fx= el 4) dr-l) ((##fx= el 5) sl-l)
                             ((##fx= el 6) wep-l) (else gen-l))))))))))

(def (%plan-emit-into! (plan : :vector) (dst : :u8vector) (offset : :fixnum)
                       req-id model-name answer-text created-s dram-avoided slot world-epoch slab-gen) => :fixnum
  (let ((need (%plan-exact-len plan
                (wire-json-escaped-byte-len req-id) (wire-fixnum-byte-len created-s)
                (wire-json-escaped-byte-len model-name) (wire-json-escaped-byte-len answer-text)
                (wire-fixnum-byte-len dram-avoided) (wire-fixnum-byte-len slot)
                (wire-fixnum-byte-len world-epoch) (wire-fixnum-byte-len slab-gen))))
    (if (or (##fx< offset 0) (##fx> (##fx+ offset need) (##u8vector-length dst)))
      -1
      (let ((n (##vector-length plan)))
        (let lp ((i 0) (p offset))
          (if (##fx>= i n)
            (##fx- p offset)
            (let ((el (##vector-ref plan i)))
              (if (u8vector? el)
                (let ((elen (##u8vector-length el)))
                  (##subu8vector-move! el 0 elen dst p)
                  (lp (##fx+ i 1) (##fx+ p elen)))
                (lp (##fx+ i 1)
                    (cond ((##fx= el 0) (wire-write-json-escaped-u8! dst p req-id))
                          ((##fx= el 1) (wire-write-fixnum-u8! dst p created-s))
                          ((##fx= el 2) (wire-write-json-escaped-u8! dst p model-name))
                          ((##fx= el 3) (wire-write-json-escaped-u8! dst p answer-text))
                          ((##fx= el 4) (wire-write-fixnum-u8! dst p dram-avoided))
                          ((##fx= el 5) (wire-write-fixnum-u8! dst p slot))
                          ((##fx= el 6) (wire-write-fixnum-u8! dst p world-epoch))
                          (else         (wire-write-fixnum-u8! dst p slab-gen))))))))))))

(def (%plan-emit-u8 (plan : :vector) req-id model-name answer-text
                    created-s dram-avoided slot world-epoch slab-gen) => :u8vector
  (let* ((need (%plan-exact-len plan
                 (wire-json-escaped-byte-len req-id) (wire-fixnum-byte-len created-s)
                 (wire-json-escaped-byte-len model-name) (wire-json-escaped-byte-len answer-text)
                 (wire-fixnum-byte-len dram-avoided) (wire-fixnum-byte-len slot)
                 (wire-fixnum-byte-len world-epoch) (wire-fixnum-byte-len slab-gen)))
         (out  (make-u8vector need 0)))
    (%plan-emit-into! plan out 0 req-id model-name answer-text
                      created-s dram-avoided slot world-epoch slab-gen)
    out))

(def (%select-json-plan (is-chat? : :boolean) (graduated? : :boolean)) => :vector
  (if is-chat?
    (if graduated? %plan-json-chat-grad %plan-json-chat-prob)
    (if graduated? %plan-json-text-grad %plan-json-text-prob)))

(def (%select-sse-plan (is-chat? : :boolean) (graduated? : :boolean)) => :vector
  (if is-chat?
    (if graduated? %plan-sse-chat-grad %plan-sse-chat-prob)
    (if graduated? %plan-sse-text-grad %plan-sse-text-prob)))

(def (encode-epistemic-short-circuit-json-into! (dst : :u8vector) (offset : :fixnum)
                                                (req-id : :string) (model-name : :string)
                                                (is-chat? : :boolean) (answer-text : :string)
                                                (created-s : :fixnum) (dram-avoided : :fixnum)
                                                (slot : :fixnum) (graduated? : :boolean)
                                                (world-epoch : :fixnum) (slab-gen : :fixnum)) => :fixnum
  (%plan-emit-into! (%select-json-plan is-chat? graduated?) dst offset
                    req-id model-name answer-text created-s dram-avoided slot world-epoch slab-gen))

(def (encode-epistemic-short-circuit-json-u8 (req-id : :string) (model-name : :string)
                                             (is-chat? : :boolean) (answer-text : :string)
                                             (created-s : :fixnum)
                                             (dram-avoided : :fixnum := 20000000)
                                             (slot : :fixnum := -1) (graduated? : :boolean := #t)
                                             (world-epoch : :fixnum := 1) (slab-gen : :fixnum := 0)) => :u8vector
  (%plan-emit-u8 (%select-json-plan is-chat? graduated?)
                 req-id model-name answer-text created-s dram-avoided slot world-epoch slab-gen))

(def (encode-epistemic-short-circuit-sse-into! (dst : :u8vector) (offset : :fixnum)
                                               (req-id : :string) (model-name : :string)
                                               (is-chat? : :boolean) (answer-text : :string)
                                               (created-s : :fixnum) (dram-avoided : :fixnum)
                                               (slot : :fixnum) (graduated? : :boolean)
                                               (world-epoch : :fixnum) (slab-gen : :fixnum)) => :fixnum
  (%plan-emit-into! (%select-sse-plan is-chat? graduated?) dst offset
                    req-id model-name answer-text created-s dram-avoided slot world-epoch slab-gen))

(def (encode-epistemic-short-circuit-sse-u8 (req-id : :string) (model-name : :string)
                                            (is-chat? : :boolean) (answer-text : :string)
                                            (created-s : :fixnum)
                                            (dram-avoided : :fixnum := 20000000)
                                            (slot : :fixnum := -1) (graduated? : :boolean := #t)
                                            (world-epoch : :fixnum := 1) (slab-gen : :fixnum := 0)) => :u8vector
  (%plan-emit-u8 (%select-sse-plan is-chat? graduated?)
                 req-id model-name answer-text created-s dram-avoided slot world-epoch slab-gen))
