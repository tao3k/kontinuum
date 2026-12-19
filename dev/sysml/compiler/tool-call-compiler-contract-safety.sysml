// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package ToolCallCompilerContractSafety {
  private import ScalarValues::*;

  requirement def UniqueDeclaredToolsReq {
    doc /* parse-openai-tools-spec rejects duplicate tool names, non-object parameters, and non-boolean parallel_tool_calls. */
  }

  requirement def BoundedParallelExtractionReq {
    doc /* extract-openai-tool-calls enforces maxItems 4 on JSON arrays and rejects arrays in non-parallel required or forced modes. */
  }

  requirement def AcquireReleaseFaultCounterReq {
    doc /* tool-call-compiler fault counter pairs acquire reads with acquire-release increments under Gambit SMP. */
  }

  part def ToolCallCompilerModule {
    attribute sourcePath : String = "compiler/contract-decoder/tool-call-compiler.ss";
    attribute maxParallelItems : Integer = 4;
    attribute faultOrder : String = "acquire-release";
  }
}
