import { INITIAL_NODES, INITIAL_TEAMMATES, SAMPLE_MESSAGES } from './data/mock.js';
import type {
	AgentTeammate,
	BackendStatusResponse,
	ChatMessage,
	ComputeNode,
	ConnectionMode,
	ExtensionReadiness,
	HarnessReadiness,
	TabId
} from './types.js';

export const MAX_MESSAGE_CHARS = 32_768;
export const MAX_CHAT_BODY_BYTES = 262_144;

const utf8Encoder = new TextEncoder();

export function buildChatBody(
	backend: 'mesh' | 'ollama',
	model: string,
	sysContent: string,
	history: Array<{ role: 'user' | 'assistant'; content: string }>,
	maxBytes = MAX_CHAT_BODY_BYTES
): string {
	const systemMsg = { role: 'system' as const, content: sysContent };
	let start = 0;
	let body = JSON.stringify({ backend, model, messages: [systemMsg, ...history] });
	while (start < history.length - 1 && utf8Encoder.encode(body).byteLength > maxBytes) {
		start += 1;
		body = JSON.stringify({ backend, model, messages: [systemMsg, ...history.slice(start)] });
	}
	if (utf8Encoder.encode(body).byteLength > maxBytes) {
		throw new Error(`Chat request exceeds the ${maxBytes.toLocaleString()} byte limit.`);
	}
	return body;
}

export function resolveTeammates(
	base: AgentTeammate[],
	status: BackendStatusResponse | null,
	mode: ConnectionMode,
	selectedAgentId: string,
	sending: boolean,
	isConfigured?: boolean
): AgentTeammate[] {
	const useConfigured = isConfigured ?? Boolean(status?.agents?.length && base === status.agents);
	const resolvedSelectedId = base.some((t) => t.id === selectedAgentId)
		? selectedAgentId
		: (base[0]?.id ?? selectedAgentId);

	return base.map((t) => {
		const isSelectedBusy = sending && t.id === resolvedSelectedId;
		if (mode === 'standby') {
			return { ...t, status: 'offline' };
		}
		if (mode !== 'live' || !status) {
			return { ...t, status: isSelectedBusy ? 'busy' : t.status };
		}
		const hasExplicitModel = useConfigured && Boolean(t.model && t.model !== 'cadre');
		const matchingNode = status.nodes.find((n) => n.backend === t.backend);
		if (matchingNode && matchingNode.activeModel && matchingNode.activeModel !== 'idle') {
			return {
				...t,
				backend: matchingNode.backend,
				model: hasExplicitModel ? t.model : matchingNode.activeModel,
				status: isSelectedBusy ? 'busy' : 'idle'
			};
		}
		if (status.activeBackend === 'mesh' || status.activeBackend === 'ollama') {
			const backend = useConfigured ? t.backend : status.activeBackend;
			const sameBackend = backend === status.activeBackend;
			const fallbackModel = backend === 'ollama' ? 'qwen2.5-coder' : 'Qwen3-8B-Q4_K_M';
			return {
				...t,
				backend,
				model: hasExplicitModel
					? t.model
					: (sameBackend ? status.defaultModel : '') ||
						(t.model && t.model !== 'cadre' ? t.model : '') ||
						fallbackModel,
				status: isSelectedBusy ? 'busy' : 'idle'
			};
		}
		return { ...t, status: isSelectedBusy ? 'busy' : 'idle' };
	});
}

function nowTime(): string {
	return new Date().toLocaleTimeString([], { hour: '2-digit', minute: '2-digit' });
}

export class CadreState {
	activeTab = $state<TabId>('session');
	commandPaletteOpen = $state(false);
	selectedAgentId = $state('cadre-core');
	messages = $state<ChatMessage[]>(SAMPLE_MESSAGES);
	draft = $state('');
	draftError = $state<string | null>(null);
	sending = $state(false);
	refreshing = $state(false);
	connectionMode = $state<ConnectionMode>('checking');
	status = $state<BackendStatusResponse | null>(null);

	#msgSeq = 100;
	#refreshSeq = 0;
	#refreshAbort: AbortController | null = null;

	baseTeammates = $derived<AgentTeammate[]>(
		this.status?.agents && this.status.agents.length > 0 ? this.status.agents : INITIAL_TEAMMATES
	);

	teammates = $derived<AgentTeammate[]>(
		resolveTeammates(
			this.baseTeammates,
			this.status,
			this.connectionMode,
			this.selectedAgentId,
			this.sending
		)
	);

	activeAgent = $derived<AgentTeammate>(
		this.teammates.find((t) => t.id === this.selectedAgentId) ?? this.teammates[0]
	);

	isReferenceNodes = $derived(
		this.connectionMode !== 'live' || !this.status || this.status.nodes.length === 0
	);

	nodes = $derived<ComputeNode[]>(
		!this.isReferenceNodes && this.status ? this.status.nodes : INITIAL_NODES
	);

	harnesses = $derived<HarnessReadiness[]>(this.status?.harnesses ?? []);

	extensions = $derived<ExtensionReadiness[]>(this.status?.extensions ?? []);

	chatEnabled = $derived(this.connectionMode === 'live' && Boolean(this.status?.chatEnabled));

	statusLabel = $derived.by(() => {
		if (this.connectionMode === 'live' && this.status) {
			return `${this.status.activeBackend} · ${this.status.defaultModel}`;
		}
		if (this.connectionMode === 'standby') {
			return 'Standby (backend stopped)';
		}
		if (this.connectionMode === 'preview') {
			return 'Static preview';
		}
		return 'Checking local node…';
	});

	setTab(tab: TabId): void {
		this.activeTab = tab;
	}

	selectAgent(agentId: string): void {
		if (this.sending) return;
		if (this.teammates.some((t) => t.id === agentId)) {
			this.selectedAgentId = agentId;
			this.activeTab = 'session';
		}
	}

	async refreshStatus(force = false): Promise<void> {
		const seq = ++this.#refreshSeq;
		this.#refreshAbort?.abort();
		const controller = new AbortController();
		this.#refreshAbort = controller;
		this.refreshing = true;
		try {
			const url = force ? '/api/status?refresh=1' : '/api/status';
			const resp = await fetch(url, {
				headers: { Accept: 'application/json' },
				signal: controller.signal
			});
			if (seq !== this.#refreshSeq) return;
			if (!resp.ok) {
				this.connectionMode = 'preview';
				this.status = null;
				return;
			}
			const data = (await resp.json()) as BackendStatusResponse;
			if (seq !== this.#refreshSeq) return;
			if (!data || typeof data.activeBackend !== 'string' || !Array.isArray(data.nodes)) {
				this.connectionMode = 'preview';
				this.status = null;
				return;
			}
			this.status = data;
			this.connectionMode = data.activeBackend === 'standby' ? 'standby' : 'live';
		} catch {
			if (seq !== this.#refreshSeq) return;
			this.connectionMode = 'preview';
			this.status = null;
		} finally {
			if (seq === this.#refreshSeq) {
				this.refreshing = false;
				this.#refreshAbort = null;
			}
		}
	}

	async sendMessage(rawText: string): Promise<boolean> {
		const text = rawText.trim();
		if (!text || this.sending) return false;

		const charCount = Array.from(text).length;
		if (charCount > MAX_MESSAGE_CHARS) {
			this.draftError = `Prompt exceeds the ${MAX_MESSAGE_CHARS.toLocaleString()} character limit (${charCount.toLocaleString()} characters).`;
			return false;
		}
		this.draftError = null;

		const agent = this.activeAgent;
		const isLiveChat = this.connectionMode === 'live' && Boolean(this.status?.chatEnabled);
		const userMsg: ChatMessage = {
			id: `msg-${++this.#msgSeq}`,
			role: 'user',
			content: text,
			...(isLiveChat ? {} : { isPreview: true }),
			timestamp: nowTime()
		};

		let body: string | null = null;
		if (isLiveChat) {
			const history = [...this.messages, userMsg]
				.filter(
					(m) =>
						!m.isPreview &&
						(m.role === 'user' || (m.role === 'assistant' && !m.isError))
				)
				.slice(-16)
				.map((m) => ({ role: m.role as 'user' | 'assistant', content: m.content }));
			const sysContent =
				agent.systemPrompt ||
				`You are ${agent.name} (${agent.handle}), ${agent.role}. ${agent.description}`;
			try {
				body = buildChatBody(agent.backend, agent.model, sysContent, history);
			} catch (err) {
				this.draftError =
					err instanceof Error
						? err.message
						: `Chat request exceeds the ${MAX_CHAT_BODY_BYTES.toLocaleString()} byte limit.`;
				return false;
			}
		}

		this.messages = [...this.messages, userMsg];
		this.draft = '';

		if (this.connectionMode === 'standby') {
			this.messages = [
				...this.messages,
				{
					id: `msg-${++this.#msgSeq}`,
					role: 'assistant',
					author: agent.handle,
					isError: true,
					content:
						"Local inference is in standby (no active MeshLLM or Ollama model detected). Start your node with 'cadre serve' and refresh.",
					timestamp: nowTime()
				}
			];
			return true;
		}

		if (this.connectionMode === 'live' && this.status && !this.status.chatEnabled) {
			this.messages = [
				...this.messages,
				{
					id: `msg-${++this.#msgSeq}`,
					role: 'assistant',
					author: agent.handle,
					isError: true,
					content:
						"Chat proxy is disabled on non-loopback listeners. Run 'cadre web' locally on 127.0.0.1 or enable services.cadre.web.enableChatProxy.",
					timestamp: nowTime()
				}
			];
			return true;
		}

		if (this.connectionMode !== 'live') {
			this.messages = [
				...this.messages,
				{
					id: `msg-${++this.#msgSeq}`,
					role: 'assistant',
					author: agent.handle,
					isPreview: true,
					content: `[Preview mode — run 'cadre web' to connect ${agent.handle} to local MeshLLM or Ollama inference.]`,
					timestamp: nowTime()
				}
			];
			return true;
		}

		this.sending = true;
		try {
			const resp = await fetch('/api/chat', {
				method: 'POST',
				headers: { 'Content-Type': 'application/json', Accept: 'application/json' },
				body: body!
			});

			const payload = (await resp.json().catch(() => ({}))) as {
				reply?: string;
				error?: string;
			};
			if (!resp.ok) {
				this.messages = [
					...this.messages,
					{
						id: `msg-${++this.#msgSeq}`,
						role: 'assistant',
						author: agent.handle,
						isError: true,
						content: payload.error || `Local inference request failed (HTTP ${resp.status}).`,
						timestamp: nowTime()
					}
				];
				return true;
			}

			this.messages = [
				...this.messages,
				{
					id: `msg-${++this.#msgSeq}`,
					role: 'assistant',
					author: agent.handle,
					content: payload.reply || '(empty response)',
					timestamp: nowTime()
				}
			];
			return true;
		} catch (err) {
			this.messages = [
				...this.messages,
				{
					id: `msg-${++this.#msgSeq}`,
					role: 'assistant',
					author: agent.handle,
					isError: true,
					content: `Failed to reach local Cadre server: ${err instanceof Error ? err.message : String(err)}`,
					timestamp: nowTime()
				}
			];
			return true;
		} finally {
			this.sending = false;
		}
	}
}

export const cadre = new CadreState();
