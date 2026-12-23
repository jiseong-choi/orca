import { isAiVaultAgent } from '../../../../shared/ai-vault/contracts/ai-vault-types'
import { isBotGroupMemberSession } from '../../../../shared/bots/bot-group'
import { folderWorkspaceKey } from '../../../../shared/workspace/identity/workspace-scope'
import { shareIdOfSharedHostId } from '../../../../shared/workspace/identity/shared-folder-workspace-id'
import {
  writeAiVaultSessionDragData,
  AI_VAULT_SESSION_DRAG_START_EVENT,
  AI_VAULT_SESSION_DRAG_END_EVENT
} from '@/lib/agent-session/resume/history/ai-vault-session-drag'
import type { DragEvent } from 'react'
import type { Bot } from '../../../../shared/bot-types'
import type { BotChatTreeChat } from '../../../../shared/bots/bot-chat-tree'

export function botSidebarChatDrag(bot: Bot, chat: BotChatTreeChat, title: string) {
  const sessionId = chat.liveSessionId ?? chat.chatId
  const agent = bot.agent
  if (
    chat.run ||
    isBotGroupMemberSession(sessionId) ||
    shareIdOfSharedHostId(bot.hostId) ||
    !isAiVaultAgent(agent)
  ) {
    return { draggable: false }
  }

  return {
    draggable: true,
    onDragStart(event: DragEvent<HTMLDivElement>) {
      event.stopPropagation()
      writeAiVaultSessionDragData(event.dataTransfer, {
        agent,
        sessionId,
        structuredSession: { sessionId, workspaceId: folderWorkspaceKey(bot.folderWorkspaceId) },
        sessionExecutionHostId: bot.hostId,
        sidebarChat: true,
        title,
        command: ''
      })
      window.dispatchEvent(new Event(AI_VAULT_SESSION_DRAG_START_EVENT))
    },
    onDragEnd() {
      window.dispatchEvent(new Event(AI_VAULT_SESSION_DRAG_END_EVENT))
    }
  }
}
