;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Sealed Yuanxu Scope Contract for `Kernel.bitplane-dma` (`kernel/bitplane-dma/types.ss`).
;;;Strictly pure `Kernel` plane (`KERNEL_IMPORTS_HIGHER == 0`).

(import (only-in :clan/poo/object .cc)
        (only-in :clan/poo/type define-type Object Record)
        (only-in :tao3k/kontinuum/std/contracts/types ProcedureType))

(export BitplaneDmaScopeType)

(declare (block) (standard-bindings) (extended-bindings))

(define-type BitplaneDmaScopeType
  (.cc (Record KernelBitplaneDmaProto.:          [Object]
               bitplane-dma-engine-admissible?:  [ProcedureType]
               bitplane-dma-supported-features:  [ProcedureType]
               resolve-backend-shannon-channel:  [ProcedureType])
       identity: 'kernel/bitplane-dma/scope))
