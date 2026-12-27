<script lang="ts">
	import type { AgentTeammate, ChatMessage, ConnectionMode } from '../types.js';
	import StatusDot from '@kleinbem/web-config/components/StatusDot';

	let {
		agent,
		messages = [],
		draft = $bindable(''),
		draftError = null,
		sending = false,
		connectionMode = 'preview',
		chatEnabled = false,
		onSendMessage,
		onClearDraftError
	}: {
		agent: AgentTeammate;
		messages: ChatMessage[];
		draft?: string;
		draftError?: string | null;
		sending?: boolean;
		connectionMode?: ConnectionMode;
		chatEnabled?: boolean;
		onSendMessage: (text: string) => boolean | void | Promise<boolean | void>;
		onClearDraftError?: () => void;
	} = $props();

	let localError = $state<string | null>(null);
	let displayedError = $derived(draftError ?? localError);

	let sessionStatusLabel = $derived.by(() => {
		if (sending) return 'Generating…';
		if (connectionMode === 'live' && chatEnabled) return 'Local Inference Ready';
		if (connectionMode === 'live') return 'Status Live · Chat Locked';
		if (connectionMode === 'standby') return 'Backend Standby';
		if (connectionMode === 'checking') return 'Connecting…';
		return 'Preview Mode';
	});

	let sessionDotStatus = $derived<'healthy' | 'checking' | 'unknown'>(
		sending || connectionMode === 'checking'
			? 'checking'
			: connectionMode === 'live' && chatEnabled
				? 'healthy'
				: 'unknown'
	);

	async function handleSend() {
		const text = draft.trim();
		if (!text || sending) return;
		localError = null;
		onClearDraftError?.();
		await onSendMessage(text);
	}

	function handleKeyDown(e: KeyboardEvent) {
		if (e.key === 'Enter' && !e.shiftKey && !e.isComposing) {
			e.preventDefault();
			handleSend();
		}
	}

	function autoScroll(node: HTMLDivElement) {
		$effect(() => {
			void messages.length;
			void sending;
			node.scrollTop = node.scrollHeight;
		});
	}
</script>

<div class="flex flex-col h-[calc(100vh-12rem)] min-h-[500px] rounded-2xl border border-line bg-surface shadow-xs overflow-hidden">
	<div class="px-5 py-3.5 border-b border-line flex items-center justify-between gap-3 bg-surface-high">
		<div class="flex items-center gap-3 min-w-0">
			<div
				aria-hidden="true"
				class="h-8 w-8 shrink-0 rounded-lg bg-status-warning-soft border border-status-warning-border flex items-center justify-center text-status-warning font-bold select-none"
			>
				{agent.avatar}
			</div>
			<div class="min-w-0">
				<div class="flex items-center gap-2">
					<span class="font-bold text-sm text-heading">{agent.name}</span>
					<span class="text-xs font-mono text-muted">{agent.handle}</span>
				</div>
				<p class="text-[11px] font-mono text-muted truncate">
					{agent.model} · {agent.backend === 'mesh' ? 'MeshLLM cluster' : 'Ollama'}
				</p>
			</div>
		</div>

		<div class="flex items-center gap-2 text-xs font-mono text-muted shrink-0">
			<StatusDot status={sessionDotStatus} size="sm" pulse={sending || (connectionMode === 'live' && chatEnabled)} />
			<span>{sessionStatusLabel}</span>
		</div>
	</div>

	<div
		role="log"
		aria-label="Conversation timeline"
		aria-live="polite"
		aria-busy={sending}
		{@attach autoScroll}
		class="flex-1 overflow-y-auto p-5 space-y-4"
	>
		{#each messages as msg (msg.id)}
			{#if msg.role === 'thought'}
				<details
					open
					class="p-3 rounded-xl bg-status-warning-soft border border-status-warning-border text-xs text-fg font-mono"
				>
					<summary class="cursor-pointer select-none flex items-center gap-2 font-semibold text-[11px] uppercase tracking-wider text-status-warning">
						<span aria-hidden="true">🧠</span>
						<span>Reasoning Step</span>
						{#if msg.isPreview}
							<span class="px-1.5 py-0.5 rounded bg-surface-high border border-line text-[10px] font-mono uppercase tracking-wider text-muted">
								Preview
							</span>
						{/if}
						<span class="text-muted font-normal">({msg.timestamp})</span>
					</summary>
					<p class="mt-1.5 whitespace-pre-wrap leading-relaxed">{msg.content}</p>
				</details>
			{:else if msg.role === 'user'}
				<div class="flex justify-end">
					<div class="max-w-xl p-3.5 rounded-2xl bg-accent text-accent-fg text-sm shadow-xs">
						<p class="whitespace-pre-wrap leading-relaxed">{msg.content}</p>
						<div class="flex items-center justify-end gap-2 text-[10px] text-accent-fg/90 mt-1 font-mono">
							{#if msg.isPreview}
								<span class="px-1.5 py-0.5 rounded bg-accent-hover text-accent-fg uppercase tracking-wider">
									Preview
								</span>
							{/if}
							<span>{msg.timestamp}</span>
						</div>
					</div>
				</div>
			{:else}
				<div class="flex justify-start">
					<div
						class="max-w-2xl w-full p-4 rounded-2xl border text-sm {msg.isError
							? 'bg-status-danger-soft border-status-danger-border text-fg'
							: 'bg-surface-high border-line text-fg'}"
					>
						<div class="flex items-center gap-2 mb-2 font-mono text-[11px] text-muted">
							<span class="font-bold {msg.isError ? 'text-status-danger' : 'text-accent-soft-fg'}">
								{msg.author ?? agent.handle}
							</span>
							{#if msg.isPreview}
								<span class="px-1.5 py-0.5 rounded bg-surface border border-line text-[10px] uppercase tracking-wider text-muted">
									Preview
								</span>
							{/if}
							<span>•</span>
							<span>{msg.timestamp}</span>
						</div>

						<p class="whitespace-pre-wrap leading-relaxed">{msg.content}</p>

						{#if msg.toolCalls && msg.toolCalls.length > 0}
							<div class="mt-3 pt-3 border-t border-line space-y-2">
								<span class="text-[10px] font-mono uppercase tracking-wider text-muted">ACP Tool Execution</span>
								{#each msg.toolCalls as tc, idx (`${tc.tool}-${idx}`)}
									<div class="p-2.5 rounded-lg bg-bg border border-line text-fg font-mono text-xs overflow-x-auto">
										<div class="flex items-center justify-between text-muted text-[10px] mb-1">
											<span>tool: {tc.tool}</span>
											<span class={tc.status === 'failed' ? 'text-status-danger' : tc.status === 'running' ? 'text-status-warning' : 'text-status-success'}>
												{tc.status === 'failed' ? '✗' : tc.status === 'running' ? '…' : '✓'} {tc.status}
											</span>
										</div>
										{#if tc.input}
											<div class="text-status-warning">$ {tc.input}</div>
										{/if}
										{#if tc.output}
											<div class="text-fg mt-1 text-[11px] whitespace-pre-wrap">{tc.output}</div>
										{/if}
									</div>
								{/each}
							</div>
						{/if}
					</div>
				</div>
			{/if}
		{/each}

		{#if sending}
			<div class="flex justify-start">
				<div class="px-4 py-3 rounded-2xl bg-surface-high border border-line text-xs font-mono text-muted flex items-center gap-2">
					<StatusDot status="checking" size="sm" pulse />
					<span>{agent.handle} is generating on {agent.backend} ({agent.model})…</span>
				</div>
			</div>
		{/if}
	</div>

	<div class="p-4 border-t border-line bg-surface-high">
		<div class="relative flex items-center rounded-xl border border-outline bg-bg focus-within:ring-2 focus-within:ring-accent/30 focus-within:border-accent transition-all">
			<textarea
				bind:value={draft}
				oninput={() => {
					localError = null;
					onClearDraftError?.();
				}}
				onkeydown={handleKeyDown}
				aria-label="Message {agent.handle}"
				placeholder="Message {agent.handle}... (Enter to send, Shift+Enter for newline)"
				rows="1"
				class="w-full py-3 px-3.5 text-sm bg-transparent outline-none resize-none text-heading placeholder:text-muted"
			></textarea>
			<button
				type="button"
				onclick={handleSend}
				disabled={!draft.trim() || sending}
				aria-label="Send message"
				title="Send message"
				class="m-1.5 p-2 rounded-lg bg-accent hover:bg-accent-hover disabled:opacity-40 disabled:hover:bg-accent text-accent-fg transition-colors cursor-pointer shrink-0"
			>
				<svg aria-hidden="true" class="w-4 h-4" fill="none" viewBox="0 0 24 24" stroke="currentColor">
					<path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M12 19l9 2-9-18-9 18 9-2zm0 0v-8" />
				</svg>
			</button>
		</div>
		{#if displayedError}
			<p role="alert" class="mt-2 px-1 text-xs font-mono text-status-danger">
				{displayedError}
			</p>
		{/if}
		<div class="flex items-center justify-between text-[11px] text-muted font-mono mt-2 px-1">
			<span>Press ⌘K to switch agents or views</span>
			<span>Local Inference · 0 telemetry</span>
		</div>
	</div>
</div>
