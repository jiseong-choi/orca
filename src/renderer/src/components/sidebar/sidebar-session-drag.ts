import type { DragEvent } from 'react'
import { useAppStore } from '@/store'
import { chatPaneKeySessionId } from '../../../../shared/agent-session/view/chat-pane-address'
import { isAiVaultAgent } from '../../../../shared/ai-vault/contracts/ai-vault-types'
import { shareIdOfSharedHostId } from '../../../../shared/workspace/identity/shared-folder-workspace-id'
import { isOwnWorkspaceKey } from '@/lib/workspace/ownership/own-workspace-entries'
import type { ExecutionHostId } from '../../../../shared/execution-host/execution-host'
import {
  writeAiVaultSessionDragData,
  AI_VAULT_SESSION_DRAG_START_EVENT,
  AI_VAULT_SESSION_DRAG_END_EVENT
} from '@/lib/agent-session/resume/history/ai-vault-session-drag'

export function sidebarSessionDrag(
  paneKey: string,
  workspaceId: string,
  agentType: string,
  title: string,
  hostId?: ExecutionHostId
) {
  const sessionId = chatPaneKeySessionId(paneKey)
  if (!sessionId || !isAiVaultAgent(agentType) || !isOwnWorkspaceKey(workspaceId)) {
    return { draggable: false }
  }
  return {
    draggable: true,
    onDragStart(event: DragEvent<HTMLElement>) {
      event.stopPropagation()
      const tabs = useAppStore.getState().unifiedTabsByWorktree[workspaceId] ?? []
      const owners = new Set(
        tabs
          .filter((tab) => tab.contentType === 'agent-session' && tab.entityId === sessionId)
          .map((tab) => tab.executionHostId)
      )
      const owner = hostId ?? (owners.size === 1 ? [...owners][0] : undefined)
      if (!owner || shareIdOfSharedHostId(owner)) {
        event.preventDefault()
        return
      }
      writeAiVaultSessionDragData(event.dataTransfer, {
        agent: agentType,
        sessionId,
        title: title || agentType,
        command: '',
        sessionExecutionHostId: owner,
        sidebarChat: true,
        structuredSession: { workspaceId, sessionId }
      })
      window.dispatchEvent(new Event(AI_VAULT_SESSION_DRAG_START_EVENT))
    },
    onDragEnd() {
      window.dispatchEvent(new Event(AI_VAULT_SESSION_DRAG_END_EVENT))
    }
  }
}
