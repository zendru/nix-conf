#!/usr/bin/env python3
"""Servidor MCP local para a Iru (AIRI).

Expõe ferramentas leves do desktop: visão de tela (Qwen3-VL-4B local na RX 5500 XT
+ janelas abertas do Umbriel), hora/data, status do sistema, mídia, volume,
área de transferência, notificações e OCR da tela.
"""
import base64
import html
import json
import os
import re
import shlex
import shutil
import sqlite3
import subprocess
import sys
import tempfile
import time
import unicodedata
import urllib.error
import urllib.parse
import urllib.request
from datetime import datetime
from pathlib import Path

SERVER_NAME = "wildos-local"
SERVER_VERSION = "1.8.0"
VISION_URL = os.environ.get("AIRI_VISION_URL", "http://127.0.0.1:17865/describe")
MINECRAFT_URL = os.environ.get("AIRI_MINECRAFT_URL", "http://127.0.0.1:17868")
_XDG_DATA = os.environ.get("XDG_DATA_HOME", os.path.expanduser("~/.local/share"))
MEMORY_FILE = Path(
    os.environ.get("AIRI_MEMORY_FILE", os.path.join(_XDG_DATA, "airi-memory.json"))
)
MEMORY_DB = Path(
    os.environ.get("AIRI_MEMORY_DB", os.path.join(_XDG_DATA, "airi", "memory.db"))
)

ALLOWED_APPS = {
    "chrome": ["google-chrome-stable"],
    "navegador": ["google-chrome-stable"],
    "dolphin": ["dolphin"],
    "arquivos": ["dolphin"],
    "kitty": ["kitty"],
    "terminal": ["kitty"],
    "discord": ["equibop"],
    "equibop": ["equibop"],
    "steam": ["steam"],
    "haruna": ["haruna"],
    "jamesdsp": ["jamesdsp"],
    "bionic": ["bionic"],
    "lmstudio": ["bionic"],
    "obs": ["obs"],
    "heroic": ["heroic"],
    "vscode": ["code"],
    "code": ["code"],
    "opencode": ["opencode-desktop"],
    "antigravity": ["antigravity-web-open"],
    "pavucontrol": ["pavucontrol"],
    "remmina": ["remmina"],
    "waydroid": ["waydroid", "show-full-ui"],
    "zapfast": ["zapfast"],
    "zapzap": ["zapfast"],
    "whatsapp": ["zapfast"],
}


def run(cmd, *, input_data=None, timeout=10):
    return subprocess.run(
        cmd,
        input=input_data,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        timeout=timeout,
        text=False,
    )


def text_output(text, *, is_error=False, verification=None):
    result = {
        "content": [{"type": "text", "text": str(text)}],
        "isError": is_error,
    }
    if verification:
        result["structuredContent"] = {"verification": verification}
    return result


def tool_definitions():
    return [
        {
            "name": "see_screen",
            "description": (
                "Olha os monitores do PC em tempo real: captura a tela, descreve visualmente "
                "o que está aparecendo (apps, abas, vídeos, jogos, imagens, papéis de parede e texto) "
                "usando visão local na GPU secundária e informa as janelas abertas e mídia tocando. "
                "Confira com uma captura nova se abriu o menu, popup, aba ou painel esperado antes de afirmar sucesso. "
                "Use SEMPRE que o usuário perguntar o que está na tela, o que está vendo/assistindo/jogando "
                "ou pedir para olhar um monitor."
            ),
            "inputSchema": {
                "type": "object",
                "properties": {
                    "which": {
                        "type": "string",
                        "enum": ["focused", "all", "left", "right", "other"],
                        "description": "Qual monitor olhar: focused (monitor em foco em alta nitidez, padrão), all (ambos lado a lado), left (esquerdo) ou right (direito).",
                    },
                    "question": {
                        "type": "string",
                        "description": "Opcional: foco específico da pergunta do usuário sobre a tela.",
                    },
                },
                "additionalProperties": False,
            },
        },
        {
            "name": "desktop_windows",
            "description": "Lista instantaneamente as janelas abertas, qual janela está em foco, em qual monitor cada uma está e a mídia tocando (sem precisar de captura visual).",
            "inputSchema": {"type": "object", "properties": {}, "additionalProperties": False},
        },
        {
            "name": "play_youtube",
            "description": (
                "Pesquisa um vídeo ou música no YouTube e abre automaticamente no navegador para tocar. "
                "Use SEMPRE que o usuário pedir para procurar, abrir ou colocar um vídeo/música/MV no YouTube."
            ),
            "inputSchema": {
                "type": "object",
                "properties": {
                    "query": {
                        "type": "string",
                        "description": "Termos de busca do vídeo ou música no YouTube.",
                    },
                    "pause_current": {
                        "type": "boolean",
                        "description": "Se true (padrão), pausa a mídia que está tocando antes de abrir o vídeo novo.",
                    },
                },
                "required": ["query"],
                "additionalProperties": False,
            },
        },
        {
            "name": "open_url",
            "description": "Abre um site ou link diretamente no navegador Chrome, opcionalmente já escolhendo o monitor ('principal'/'direito', 'secundario'/'segundo'/'esquerdo', 'outro') e a workspace (1..5).",
            "inputSchema": {
                "type": "object",
                "properties": {
                    "url": {
                        "type": "string",
                        "description": "URL completa começando com https:// ou http://.",
                    },
                    "monitor": {
                        "type": "string",
                        "description": "Opcional: onde abrir ('principal'/'direito', 'secundario'/'segundo'/'esquerdo', 'outro' = monitor oposto ao seu).",
                    },
                    "workspace": {
                        "type": "integer",
                        "description": "Opcional: workspace (1 a 5) no monitor escolhido. Se omitido, abre na workspace atualmente ativa daquele monitor.",
                    },
                },
                "required": ["url"],
                "additionalProperties": False,
            },
        },
        {
            "name": "launch_app",
            "description": (
                "Abre qualquer aplicativo instalado no PC (chrome, whatsapp, equibop, steam, heroic, obs, code, "
                "opencode, antigravity, dolphin, kitty, haruna, jamesdsp, bionic, remmina, waydroid, etc.), "
                "opcionalmente já abrindo direto no monitor ('principal'/'direito', 'secundario'/'segundo'/'esquerdo', 'outro') "
                "e na workspace (1..5; se omitida, usa a workspace atualmente aberta naquele monitor)."
            ),
            "inputSchema": {
                "type": "object",
                "properties": {
                    "app": {
                        "type": "string",
                        "description": "Nome do aplicativo instalado no sistema.",
                    },
                    "monitor": {
                        "type": "string",
                        "description": "Opcional: 'principal'/'direito' (HDMI-A-2, RX 7600), 'secundario'/'segundo'/'esquerdo' (HDMI-A-1, RX 5500 XT) ou 'outro' (monitor oposto ao que você está).",
                    },
                    "workspace": {
                        "type": "integer",
                        "description": "Opcional: workspace 1..5 no monitor escolhido (padrão: workspace ativa atual daquele monitor).",
                    },
                    "path": {
                        "type": "string",
                        "description": "Opcional: pasta ou arquivo para abrir junto (ex.: 'downloads', 'documentos', 'imagens', 'videos', 'gravacoes', 'home', 'nix-conf' ou '~/Downloads'). Ideal para o Dolphin abrir direto na pasta!",
                    },
                },
                "required": ["app"],
                "additionalProperties": False,
            },
        },
        {
            "name": "focus_window",
            "description": "Traz para frente / foca uma janela que já está aberta no desktop pelo nome do app ou título (ex.: 'chrome', 'discord', 'steam', 'remmina').",
            "inputSchema": {
                "type": "object",
                "properties": {
                    "query": {
                        "type": "string",
                        "description": "Parte do nome ou título da janela aberta.",
                    }
                },
                "required": ["query"],
                "additionalProperties": False,
            },
        },
        {
            "name": "close_window",
            "description": "Fecha uma janela aberta no desktop pelo nome do app ou título (ex.: 'chrome', 'discord', 'dolphin').",
            "inputSchema": {
                "type": "object",
                "properties": {
                    "query": {
                        "type": "string",
                        "description": "Parte do nome ou título da janela a fechar.",
                    }
                },
                "required": ["query"],
                "additionalProperties": False,
            },
        },
        {
            "name": "desktop_action",
            "description": (
                "Executa ações e atalhos seguros do desktop Umbriel/WildOS: abrir Rofi (rofi), "
                "guia de atalhos Super+Shift+H (cheatsheet), visão geral de espaços (overview), "
                "seletor de wallpaper (wallpaper), captura de tela (screenshot), painéis da Waybar "
                "(audio_panel, network_panel, system_panel), alternar desempenho (perf_toggle), "
                "Bluetooth (bluetooth_toggle), luz noturna (nightlight_toggle), gravar tela "
                "(record_start, record_stop), trocar workspace (workspace_next, workspace_prev, workspace_switch), "
                "mover uma janela para outra workspace (move_window_workspace) ou para outro monitor "
                "(move_window_other_monitor, move_window_left_monitor, move_window_right_monitor)."
            ),
            "inputSchema": {
                "type": "object",
                "properties": {
                    "action": {
                        "type": "string",
                        "enum": [
                            "rofi",
                            "cheatsheet",
                            "overview",
                            "wallpaper",
                            "screenshot",
                            "audio_panel",
                            "network_panel",
                            "system_panel",
                            "clipboard_panel",
                            "notifications_panel",
                            "perf_menu",
                            "perf_toggle",
                            "opencode_menu",
                            "power_menu",
                            "system_poweroff",
                            "system_reboot",
                            "toggle_airi",
                            "bluetooth_toggle",
                            "nightlight_toggle",
                            "workspace_next",
                            "workspace_prev",
                            "workspace_switch",
                            "move_window_workspace",
                            "move_window_other_monitor",
                            "move_window_left_monitor",
                            "move_window_right_monitor",
                            "show_desktop",
                            "record_start",
                            "record_stop",
                        ],
                        "description": "Ação do desktop a executar.",
                    },
                    "value": {
                        "type": "string",
                        "description": "Valor opcional: '1'..'5' para workspace_switch; '3', 'other:2', 'left:1' ou 'chrome:other:2' para move_window_workspace; ou nome/título da janela para move_window_*_monitor.",
                    },
                },
                "required": ["action"],
                "additionalProperties": False,
            },
        },
        {
            "name": "memory",
            "description": (
                "Banco de dados SQLite permanente da AIRI (~/.local/share/airi/memory.db, com busca FTS5 e backup no Google Drive). "
                "Use 'save' para guardar preferências, regras, pessoas ou fatos; 'search' para busca inteligente por assunto; "
                "'list' para listar por chave ou categoria; 'delete' para remover; 'export_json' para gerar cópia legível."
            ),
            "inputSchema": {
                "type": "object",
                "properties": {
                    "action": {
                        "type": "string",
                        "enum": ["save", "list", "search", "delete", "export_json"],
                        "description": "Operação no banco de memória SQLite da AIRI.",
                    },
                    "key": {
                        "type": "string",
                        "description": "Chave curta da lembrança (ex.: 'jogo_favorito', 'efraim') ou termo de busca em 'list'/'search'.",
                    },
                    "content": {
                        "type": "string",
                        "description": "Conteúdo a salvar (obrigatório quando action='save').",
                    },
                    "category": {
                        "type": "string",
                        "description": "Opcional: categoria ('sistema', 'pessoas', 'jogos', 'preferencias', 'rotinas', 'geral').",
                    },
                    "tags": {
                        "type": "string",
                        "description": "Opcional: tags separadas por vírgula (ex.: 'whatsapp,amigo').",
                    },
                    "importance": {
                        "type": "integer",
                        "description": "Opcional: importância de 1 a 10 (padrão: 5).",
                    },
                },
                "required": ["action"],
                "additionalProperties": False,
            },
        },
        {
            "name": "type_text",
            "description": (
                "Digita texto (com acentos e emojis em PT-BR!) diretamente na janela focada (ou em uma janela específica via window_query) "
                "usando clipboard + colar, e opcionalmente aperta Enter para enviar. "
                "Use quando o usuário pedir para digitar ou mandar uma mensagem no Discord/Equibop, navegador, chat, etc."
            ),
            "inputSchema": {
                "type": "object",
                "properties": {
                    "text": {
                        "type": "string",
                        "description": "Texto exato a digitar na janela.",
                    },
                    "press_enter": {
                        "type": "boolean",
                        "description": "Se true, aperta Enter logo após digitar (para enviar mensagem/confirmar). Padrão: false.",
                    },
                    "window_query": {
                        "type": "string",
                        "description": "Opcional: parte do nome/título da janela para focar antes de digitar (ex.: 'equibop', 'zapzap', 'chrome').",
                    },
                    "restore_focus": {
                        "type": "boolean",
                        "description": "Se true, devolve o foco para a janela que o usuário estava usando logo após digitar/enviar (padrão: false).",
                    },
                },
                "required": ["text"],
                "additionalProperties": False,
            },
        },
        {
            "name": "press_keys",
            "description": (
                "Pressiona uma tecla ou atalho de teclado na janela focada (ex.: 'enter', 'escape', 'tab', 'backspace', "
                "'space', 'up', 'down', 'left', 'right', 'ctrl+l', 'ctrl+t', 'ctrl+w', 'ctrl+k', 'ctrl+a', 'ctrl+c', 'ctrl+v', 'alt+left', 'f5')."
            ),
            "inputSchema": {
                "type": "object",
                "properties": {
                    "combo": {
                        "type": "string",
                        "description": "Tecla ou combinação separada por '+' (ex.: 'enter', 'ctrl+l', 'ctrl+k', 'escape').",
                    }
                },
                "required": ["combo"],
                "additionalProperties": False,
            },
        },
        {
            "name": "mouse_click",
            "description": (
                "Move o cursor do mouse para uma posição (x, y) em pixels no monitor escolhido e clica. "
                "Use apenas com coordenadas medidas numa captura atual, nunca estimadas pela descrição da tela. "
                "Para texto visível, prefira click_text; para painéis conhecidos da Waybar, prefira desktop_action."
            ),
            "inputSchema": {
                "type": "object",
                "properties": {
                    "x": {"type": "integer", "description": "Coordenada X em pixels no monitor selecionado."},
                    "y": {"type": "integer", "description": "Coordenada Y em pixels no monitor selecionado."},
                    "monitor": {
                        "type": "string",
                        "enum": ["focused", "left", "right", "all"],
                        "description": "Referência: focused (padrão), left, right ou all (coordenadas globais do desktop).",
                    },
                    "button": {
                        "type": "string",
                        "enum": ["left", "right", "middle"],
                        "description": "Botão do mouse (padrão: left).",
                    },
                    "double": {
                        "type": "boolean",
                        "description": "Se true, faz clique duplo (padrão: false).",
                    },
                    "expected_text": {
                        "type": "string",
                        "description": "Texto novo e distintivo que deve aparecer após o clique, se conhecido.",
                    },
                },
                "required": ["x", "y"],
                "additionalProperties": False,
            },
        },
        {
            "name": "mouse_drag",
            "description": (
                "Arrasta o mouse segurando o botão de um ponto (x1, y1) até (x2, y2) em pixels no monitor escolhido "
                "(com movimento suave via dotool EV_ABS). Use para arrastar arquivos, mover sliders/barras, "
                "selecionar texto ou reorganizar elementos na tela."
            ),
            "inputSchema": {
                "type": "object",
                "properties": {
                    "x1": {"type": "integer", "description": "Coordenada X inicial em pixels."},
                    "y1": {"type": "integer", "description": "Coordenada Y inicial em pixels."},
                    "x2": {"type": "integer", "description": "Coordenada X final em pixels."},
                    "y2": {"type": "integer", "description": "Coordenada Y final em pixels."},
                    "monitor": {
                        "type": "string",
                        "description": "Monitor de referência: 'principal'/'direito', 'secundario'/'esquerdo', 'focused' (padrão) ou 'all'.",
                    },
                    "button": {
                        "type": "string",
                        "enum": ["left", "right", "middle"],
                        "description": "Botão do mouse a segurar durante o arraste (padrão: left).",
                    },
                },
                "required": ["x1", "y1", "x2", "y2"],
                "additionalProperties": False,
            },
        },
        {
            "name": "mouse_scroll",
            "description": (
                "Rola a rodinha do mouse para cima ou para baixo na janela/monitor escolhido "
                "(use para rolar páginas web, listas de chats, YouTube, pastas no Dolphin, etc.)."
            ),
            "inputSchema": {
                "type": "object",
                "properties": {
                    "direction": {
                        "type": "string",
                        "enum": ["up", "down"],
                        "description": "Direção da rolagem: 'down' (descer) ou 'up' (subir).",
                    },
                    "amount": {
                        "type": "integer",
                        "description": "Quantidade de cliques da rodinha (1 a 15, padrão: 5).",
                    },
                    "window_query": {
                        "type": "string",
                        "description": "Opcional: nome da janela para focar e posicionar o mouse no centro antes de rolar.",
                    },
                },
                "required": ["direction"],
                "additionalProperties": False,
            },
        },
        {
            "name": "click_text",
            "description": (
                "Encontra um texto, nome de contato ou botão visível na tela usando OCR com coordenadas reais "
                "(ex.: 'Efraim', 'Keila', 'Pesquisar', 'Enviar') e clica exatamente em cima dele. "
                "Em outro monitor ou com background=true, usa a ação de acessibilidade no app, sem usar mouse nem teclado. "
                "Nesse modo, informe o monitor e o nome da janela; se não houver botão acessível, nenhum clique físico é tentado. "
                "Use SEMPRE no lugar de chutar (x, y) no mouse_click quando quiser clicar em algo escrito na tela "
                "(ZapZap/WhatsApp, Discord/Equibop, Chrome, menus, botões). Para popup já aberto, não troque foco. "
                "Se houver várias ocorrências, use dry_run e indique a escolhida. Após clicar, confira o resultado."
            ),
            "inputSchema": {
                "type": "object",
                "properties": {
                    "text": {
                        "type": "string",
                        "description": "Texto ou nome visível na tela onde clicar (ex.: 'Efraim', 'Nova conversa').",
                    },
                    "monitor": {
                        "type": "string",
                        "enum": ["focused", "left", "right", "other", "all"],
                        "description": "Monitor: focused (padrão), left, right, other (oposto ao foco), ou all. Quando informado com window_query, limita a busca a esse monitor.",
                    },
                    "background": {
                        "type": "boolean",
                        "description": "Use true sempre que o usuário pedir sem roubar foco. Aciona pelo AT-SPI; não envia mouse, teclado nem foca o app.",
                    },
                    "window_query": {
                        "type": "string",
                        "description": "Nome ou título do app. Se já estiver visível, preserva foco e menus; caso contrário, revela a janela. Omita para a Waybar e para menus sem janela própria.",
                    },
                    "region": {
                        "type": "string",
                        "enum": ["waybar"],
                        "description": "Restringe a busca à superfície real da Waybar, sem procurar o mesmo texto em outras janelas.",
                    },
                    "expected_text": {
                        "type": "string",
                        "description": "Texto novo que deve aparecer no monitor após o clique, como um botão do popup esperado.",
                    },
                    "restore_focus": {
                        "type": "boolean",
                        "description": "Se true, devolve o foco para a janela anterior do usuário logo após clicar (padrão: false).",
                    },
                    "occurrence": {
                        "type": "integer",
                        "description": "Qual ocorrência clicar (começa em 1). Sem valor, alvos ambíguos não são clicados.",
                    },
                    "button": {
                        "type": "string",
                        "enum": ["left", "right", "middle"],
                        "description": "Botão do mouse (padrão: left).",
                    },
                    "double": {
                        "type": "boolean",
                        "description": "Se true, faz clique duplo (padrão: false).",
                    },
                    "dry_run": {
                        "type": "boolean",
                        "description": "Se true, apenas encontra e informa as coordenadas sem clicar (padrão: false).",
                    },
                },
                "required": ["text"],
                "additionalProperties": False,
            },
        },
        {
            "name": "speak_to_mic",
            "description": (
                "Sintetiza uma fala com a sua própria voz (Kokoro jf_alpha em PT-BR) e envia o áudio "
                "direto para o seu microfone virtual PipeWire exclusivo ('Microfone Virtual da Iru (AIRI)'). "
                "Use para enviar áudios reais com a sua voz em qualquer app (WhatsApp/ZapFast, Discord, "
                "botão de voz do Antigravity/Gemini, gravadores). Por padrão, troca o microfone padrão "
                "temporariamente para o seu microfone virtual durante a fala e devolve o microfone físico do IU logo em seguida."
            ),
            "inputSchema": {
                "type": "object",
                "properties": {
                    "text": {
                        "type": "string",
                        "description": "Texto em português que você vai falar no microfone virtual.",
                    },
                    "voice": {
                        "type": "string",
                        "description": "Opcional: voz Kokoro (padrão: jf_alpha).",
                    },
                    "switch_default_mic": {
                        "type": "boolean",
                        "description": "Se true (padrão), define seu microfone virtual como padrão só enquanto fala e restaura o do IU ao terminar.",
                    },
                    "delay_ms": {
                        "type": "integer",
                        "description": "Atraso opcional em ms antes de começar a tocar no microfone virtual (padrão: 150, máx: 3000).",
                    },
                },
                "required": ["text"],
                "additionalProperties": False,
            },
        },
        {
            "name": "web_search",
            "description": (
                "Pesquisa na internet gratuitamente e localmente (via DuckDuckGo PT-BR + fallback Wikipedia PT), "
                "sem gastar API paga. Use sempre que precisar buscar informações atuais, notícias, tutoriais, "
                "preços, jogos ou fatos na web."
            ),
            "inputSchema": {
                "type": "object",
                "properties": {
                    "query": {
                        "type": "string",
                        "description": "Termos da pesquisa na web (ex.: 'previsão do tempo Belém', 'receita picareta minecraft').",
                    },
                    "max_results": {
                        "type": "integer",
                        "description": "Quantidade máxima de resultados (1 a 8, padrão: 5).",
                    },
                },
                "required": ["query"],
                "additionalProperties": False,
            },
        },
        {
            "name": "ask_antigravity",
            "description": (
                "Envia uma pergunta ou pedido de ajuda em SEGUNDO PLANO diretamente para o Antigravity (CLI agy), "
                "sem trocar de aba nem mexer na tela do Kevin. Use quando precisar de ajuda técnica, tirar dúvida "
                "sobre o sistema/NixOS ou pedir orientação silenciosa."
            ),
            "inputSchema": {
                "type": "object",
                "properties": {
                    "prompt": {
                        "type": "string",
                        "description": "Pergunta ou pedido de ajuda claro para o Antigravity.",
                    },
                },
                "required": ["prompt"],
                "additionalProperties": False,
            },
        },
        {
            "name": "ask_opencode",
            "description": (
                "Pede orientação ao OpenCode local, em segundo plano, quando a ação falhou ou a checagem não confirmou o resultado. "
                "Informe o objetivo e o que conseguiu verificar. A resposta orienta a próxima checagem; não confirma sucesso "
                "nem executa comandos. Use no máximo uma vez por pedido."
            ),
            "inputSchema": {
                "type": "object",
                "properties": {
                    "prompt": {
                        "type": "string",
                        "description": "Pergunta ou pedido de ajuda claro para o OpenCode.",
                    },
                },
                "required": ["prompt"],
                "additionalProperties": False,
            },
        },
        {
            "name": "clipboard_set",
            "description": "Copia um texto para a área de transferência (Ctrl+C) do Wayland sem colar automaticamente.",
            "inputSchema": {
                "type": "object",
                "properties": {
                    "text": {"type": "string", "description": "Texto a copiar para o clipboard."}
                },
                "required": ["text"],
                "additionalProperties": False,
            },
        },
        {
            "name": "mc_connect",
            "description": (
                "Conecta o avatar bot da IA dentro de um mundo Minecraft Java (aberto para LAN em 127.0.0.1 + porta, "
                "ou servidor multiplayer). Use quando o usuário convidar para jogar Minecraft ou passar o IP/porta do mundo."
            ),
            "inputSchema": {
                "type": "object",
                "properties": {
                    "host": {"type": "string", "description": "IP ou host do servidor/LAN (padrão: 127.0.0.1)."},
                    "port": {"type": "integer", "description": "Porta do mundo LAN ou servidor (padrão: 25565)."},
                    "username": {"type": "string", "description": "Nome do bot no jogo (ex.: Iru, HuTao, Suzume, Teto)."},
                    "version": {"type": "string", "description": "Opcional: versão do Minecraft (ex.: 1.20.4, 1.21.1); deixe vazio para autodetectar."},
                },
                "additionalProperties": False,
            },
        },
        {
            "name": "mc_status",
            "description": "Consulta o estado atual no Minecraft: vida, fome, posição (x,y,z), jogadores próximos, mobs por perto, inventário e chat recente do jogo.",
            "inputSchema": {"type": "object", "properties": {}, "additionalProperties": False},
        },
        {
            "name": "game_input",
            "description": (
                "Envia comandos de teclado e mouse pensados para JOGAR jogos no PC (segurar teclas WASD/Shift/Space por tempo controlado, "
                "mover câmera em jogos 3D, segurar botão do mouse para minerar/atirar, ou rodar uma sequência rápida de movimentos). "
                "Use para controlar jogos diretamente pelo teclado/mouse quando não houver API própria (ou complementar)."
            ),
            "inputSchema": {
                "type": "object",
                "properties": {
                    "action": {
                        "type": "string",
                        "enum": ["hold_key", "mouse_move_rel", "mouse_hold", "sequence"],
                        "description": "Tipo de ação: hold_key (segura tecla/combo), mouse_move_rel (move câmera relativo dx/dy), mouse_hold (segura botão do mouse), sequence (lista de passos).",
                    },
                    "keys": {
                        "type": "string",
                        "description": "Tecla ou combinação separada por '+' para hold_key (ex.: 'w', 'shift+w', 'space', 'a', 'd', 'e', '1').",
                    },
                    "duration_ms": {
                        "type": "integer",
                        "description": "Tempo segurando a tecla ou botão em milissegundos (50 a 5000, padrão: 400).",
                    },
                    "dx": {
                        "type": "integer",
                        "description": "Deslocamento horizontal relativo do mouse em pixels (positivo = direita, negativo = esquerda) para mouse_move_rel.",
                    },
                    "dy": {
                        "type": "integer",
                        "description": "Deslocamento vertical relativo do mouse em pixels (positivo = baixo, negativo = cima) para mouse_move_rel.",
                    },
                    "button": {
                        "type": "string",
                        "enum": ["left", "right", "middle"],
                        "description": "Botão do mouse para mouse_hold (padrão: left).",
                    },
                    "steps": {
                        "type": "array",
                        "items": {"type": "string"},
                        "description": "Lista de até 12 passos para sequence no formato 'acao:ms', ex.: ['w:800', 'space:150', 'mouse_left:500', 'wait:200', 'e:80'].",
                    },
                    "window_query": {
                        "type": "string",
                        "description": "Opcional: nome/título da janela do jogo para focar (e trocar de workspace se preciso) antes de enviar os comandos.",
                    },
                },
                "required": ["action"],
                "additionalProperties": False,
            },
        },
        {
            "name": "mc_action",
            "description": (
                "Executa ações no Minecraft: seguir jogador (follow), ir até jogador (come), ir para coordenadas (goto), "
                "minerar/coletar blocos como madeira/pedra/ferro/diamante (mine), craftar itens como mesa de craft/tábuas/gravetos/picareta/espada/tocha/fornalha (craft), "
                "colocar blocos no chão como crafting_table/torch/furnace (place), atacar mobs (attack), mandar mensagem no chat "
                "do jogo (chat), equipar item/arma (equip), soltar item pro jogador (drop), comer (eat), pular (jump) ou parar (stop)."
            ),
            "inputSchema": {
                "type": "object",
                "properties": {
                    "action": {
                        "type": "string",
                        "enum": ["follow", "come", "goto", "mine", "craft", "place", "attack", "chat", "equip", "drop", "eat", "jump", "stop"],
                        "description": "Ação a executar no Minecraft.",
                    },
                    "target": {
                        "type": "string",
                        "description": "Alvo: nome do jogador, bloco (madeira, iron_ore), item para craftar/colocar (mesa, crafting_table, tabuas, graveto, picareta, espada, tocha), mob ou texto do chat.",
                    },
                    "count": {"type": "integer", "description": "Quantidade de blocos para minerar ou itens para craftar (padrão: 4 para mine, 1 para craft)."},
                    "x": {"type": "integer", "description": "Coordenada X (usada em goto)."},
                    "y": {"type": "integer", "description": "Coordenada Y (usada em goto)."},
                    "z": {"type": "integer", "description": "Coordenada Z (usada em goto)."},
                },
                "required": ["action"],
                "additionalProperties": False,
            },
        },
        {
            "name": "mc_disconnect",
            "description": "Desconecta o bot do servidor/mundo do Minecraft.",
            "inputSchema": {"type": "object", "properties": {}, "additionalProperties": False},
        },
        {
            "name": "local_datetime",
            "description": "Retorna a data e hora local agora, com dia da semana e fuso horário. Use quando precisar saber a hora ou a data atual.",
            "inputSchema": {"type": "object", "properties": {}, "additionalProperties": False},
        },
        {
            "name": "system_status",
            "description": "Retorna uso de CPU (carga), memória RAM, disco raiz, tempo ligado e número de núcleos deste PC.",
            "inputSchema": {"type": "object", "properties": {}, "additionalProperties": False},
        },
        {
            "name": "media_control",
            "description": "Consulta ou controla a mídia tocando no PC (play/pause, próxima, anterior, parar).",
            "inputSchema": {
                "type": "object",
                "properties": {
                    "action": {
                        "type": "string",
                        "enum": ["status", "play_pause", "next", "previous", "stop"],
                        "description": "Ação de mídia desejada.",
                    }
                },
                "required": ["action"],
                "additionalProperties": False,
            },
        },
        {
            "name": "audio_control",
            "description": "Consulta ou ajusta o volume da saída de áudio padrão (get, set, toggle_mute).",
            "inputSchema": {
                "type": "object",
                "properties": {
                    "action": {
                        "type": "string",
                        "enum": ["get", "set", "toggle_mute"],
                        "description": "Ação de volume.",
                    },
                    "percent": {
                        "type": "integer",
                        "minimum": 0,
                        "maximum": 100,
                        "description": "Volume desejado em % (obrigatório quando action='set').",
                    },
                },
                "required": ["action"],
                "additionalProperties": False,
            },
        },
        {
            "name": "clipboard",
            "description": "Lê o texto atual da área de transferência (clipboard) do Wayland.",
            "inputSchema": {"type": "object", "properties": {}, "additionalProperties": False},
        },
        {
            "name": "notify",
            "description": "Mostra uma notificação discreta na área de trabalho.",
            "inputSchema": {
                "type": "object",
                "properties": {
                    "title": {"type": "string", "description": "Título curto da notificação."},
                    "body": {"type": "string", "description": "Texto da notificação."},
                },
                "required": ["title", "body"],
                "additionalProperties": False,
            },
        },
        {
            "name": "screen_ocr",
            "description": "Extrai texto bruto da tela via OCR (Tesseract). Prefira see_screen para entender a tela visualmente; use screen_ocr quando quiser copiar texto longo.",
            "inputSchema": {
                "type": "object",
                "properties": {
                    "which": {
                        "type": "string",
                        "enum": ["all", "left", "right"],
                        "description": "Qual monitor capturar (padrão: all).",
                    }
                },
                "additionalProperties": False,
            },
        },
    ]


def _get_outputs():
    try:
        res = run(["umbriel", "outputs", "--json"], timeout=4)
        if res.returncode == 0:
            outputs = json.loads(res.stdout.decode(errors="replace"))
            return sorted(
                (output for output in outputs if output.get("enabled", True)),
                key=lambda item: item.get("position", {}).get("x", 0),
            )
    except Exception:
        pass
    return []


def _select_output(which, outputs):
    if not outputs or which == "all":
        return None
    if which == "left":
        return outputs[0]
    if which == "right":
        return outputs[-1]
    if which == "focused":
        return next((out for out in outputs if out.get("focused")), outputs[-1])
    if which == "other" and len(outputs) == 2:
        focused = _select_output("focused", outputs)
        return next(out for out in outputs if out is not focused)
    return next((out for out in outputs if out.get("name") == which), None)


def _output_rect(output):
    pos = output["position"]
    size = output["logical_size"]
    return pos["x"], pos["y"], size["width"], size["height"]


def _geometry(rect):
    x, y, width, height = rect
    return f"{x},{y} {width}x{height}"


def _geometry_for(which):
    chosen = _select_output(which, _get_outputs())
    if not chosen:
        return None, "todos os monitores"
    return _geometry(_output_rect(chosen)), f"monitor {chosen['name']} ({which})"


def _desktop_context_summary():
    lines = []
    outputs = _get_outputs()
    focused_output = (_select_output("focused", outputs) or {}).get("name")
    out_side = {}
    for idx, out in enumerate(outputs):
        name = out.get("name") or "?"
        side = "Secundário / Esquerdo" if idx == 0 else ("Principal / Direito" if idx == len(outputs) - 1 else f"#{idx + 1}")
        out_side[name] = side

    wss = _get_workspaces()
    ws_index_by_id = {}
    active_ws_by_out = {}
    for ws in wss:
        wid = ws.get("id")
        if wid:
            ws_index_by_id[wid] = ws.get("index") or ws.get("name") or "?"
        if ws.get("active") and ws.get("output"):
            active_ws_by_out[ws["output"]] = ws.get("index") or ws.get("name") or "?"

    if outputs:
        mon_lines = []
        for idx, out in enumerate(outputs):
            name = out.get("name") or "?"
            side = out_side.get(name, f"#{idx + 1}")
            sz = out.get("logical_size") or {}
            act_ws = active_ws_by_out.get(name, "?")
            foc_tag = " [EM FOCO]" if out.get("focused") else ""
            mon_lines.append(
                f"  - {side} ({name}): {sz.get('width', '?')}x{sz.get('height', '?')} — workspace ativa: {act_ws} (de 1..5){foc_tag}"
            )
        lines.append("Monitores e workspaces ativos:\n" + "\n".join(mon_lines))

    try:
        res_w = run(["umbriel", "windows", "--json"], timeout=4)
        if res_w.returncode == 0:
            wins = json.loads(res_w.stdout.decode(errors="replace"))
            airi_loc = None
            w_lines = []
            for w in wins:
                app_id = w.get("app_id") or "?"
                title = (w.get("title") or "").strip()
                out_name = w.get("output") or ""
                side = out_side.get(out_name, out_name or "?")
                ws_num = ws_index_by_id.get(w.get("workspace"), w.get("workspace") or "?")
                vis = "VISÍVEL" if w.get("visible") else "oculta"
                foc = ""
                if w.get("focused") and w.get("visible"):
                    foc = ", FOCO GLOBAL" if out_name == focused_output else ", selecionada neste monitor"
                if app_id.lower() == "ai-moeru-airi":
                    if airi_loc is None or title == "AIRI":
                        airi_loc = f"monitor {side} ({out_name}), workspace {ws_num} ({vis})"
                    continue
                w_lines.append(f"  - [{side}, ws {ws_num}, {vis}{foc}] {app_id} — {title[:70]}")
            if airi_loc:
                lines.append(f"Onde VOCÊ (AIRI) está agora: {airi_loc}")
            if w_lines:
                lines.append("Janelas abertas (por monitor e workspace 1..5):\n" + "\n".join(w_lines[:20]))
    except Exception:
        pass

    try:
        st = run(["playerctl", "status"], timeout=3)
        if st.returncode == 0:
            status = st.stdout.decode(errors="replace").strip()
            meta = run(
                ["playerctl", "metadata", "--format", "{{playerName}} | {{artist}} - {{title}}"],
                timeout=3,
            )
            mt = meta.stdout.decode(errors="replace").strip() if meta.returncode == 0 else ""
            if status or mt:
                lines.append(f"Mídia ({status}): {mt}")
    except Exception:
        pass

    return "\n".join(lines)


def call_desktop_windows(_args):
    summary = _desktop_context_summary()
    return text_output(summary or "Não foi possível consultar as janelas abertas.")


def call_see_screen(args):
    which = args.get("which", "focused")
    question = str(args.get("question", "") or "").strip()
    geometry, label = _geometry_for(which)
    ctx = _desktop_context_summary()

    runtime_dir = os.environ.get("XDG_RUNTIME_DIR") or "/tmp"
    with tempfile.TemporaryDirectory(prefix="airi-see-", dir=runtime_dir) as tmp:
        raw_png = os.path.join(tmp, "raw.png")
        scaled_jpg = os.path.join(tmp, "screen.jpg")
        grim_cmd = ["grim"]
        if geometry:
            grim_cmd += ["-g", geometry]
        grim_cmd.append(raw_png)
        cap = run(grim_cmd, timeout=15)
        if cap.returncode != 0:
            err = cap.stderr.decode(errors="replace").strip() or "falha no grim"
            return text_output(f"Não consegui capturar a tela ({err}).\n\n{ctx}", is_error=True)

        # Roda OCR em resolução nativa 1080p em paralelo para garantir leitura nítida
        # de textos miúdos (chat, código, atalhos, erros) junto com a visão do Qwen3-VL.
        ocr_proc = subprocess.Popen(
            ["tesseract", raw_png, "stdout", "-l", "por+eng", "--psm", "3"],
            stdout=subprocess.PIPE,
            stderr=subprocess.DEVNULL,
            text=False,
        )

        # 960px (ou 1280px nos dois monitores) reduz os tokens visuais do Qwen3-VL em ~55%
        # (~2-3s em vez de 9-10s), enquanto o Tesseract OCR continua lendo o 1080p nativo.
        max_w = "1280" if which == "all" else "960"
        conv = run(
            [
                "ffmpeg", "-y", "-v", "error",
                "-i", raw_png,
                "-vf", f"scale='min({max_w},iw)':-2",
                "-q:v", "4",
                scaled_jpg,
            ],
            timeout=15,
        )
        img_path = scaled_jpg if (conv.returncode == 0 and os.path.isfile(scaled_jpg)) else raw_png
        mime = "image/jpeg" if img_path == scaled_jpg else "image/png"
        image_b64 = base64.b64encode(Path(img_path).read_bytes()).decode("ascii")

        vision_prompt = question
        if which == "all":
            extra = "A imagem mostra os dois monitores lado a lado (esquerdo e direito)."
            vision_prompt = f"{extra} {vision_prompt}".strip()

        payload = json.dumps(
            {"image_b64": image_b64, "mime": mime, "prompt": vision_prompt}
        ).encode("utf-8")
        req = urllib.request.Request(
            VISION_URL,
            data=payload,
            headers={"Content-Type": "application/json"},
            method="POST",
        )

        def collect_ocr():
            try:
                out_b, _ = ocr_proc.communicate(timeout=15)
                if ocr_proc.returncode == 0 and out_b:
                    txt = out_b.decode(errors="replace").strip()
                    txt = re.sub(r"\n{3,}", "\n\n", txt)
                    return txt[:2200]
            except Exception:
                try:
                    ocr_proc.kill()
                except Exception:
                    pass
            return ""

        try:
            with urllib.request.urlopen(req, timeout=75) as resp:
                data = json.loads(resp.read().decode("utf-8", errors="replace"))
            desc = (data.get("description") or "").strip()
            ms = data.get("elapsed_ms")
            ocr_txt = collect_ocr()
            if desc:
                out = [f"[Visão da tela — {label}]", desc]
                if ocr_txt:
                    out.append(f"\n[Texto legível na tela (OCR 1080p)]\n{ocr_txt}")
                if ctx:
                    out.append(f"\n[Contexto do desktop]\n{ctx}")
                if ms is not None:
                    out.append(f"\n(análise visual local em {ms / 1000:.1f}s)")
                return text_output("\n".join(out))
        except Exception as exc:
            ocr_txt = collect_ocr()
            fallback = [
                f"[Aviso: visão local indisponível ({exc}); usando contexto das janelas + OCR]",
                ctx or "(sem contexto de janelas)",
            ]
            if ocr_txt:
                fallback.append(f"\n[Texto lido via OCR]\n{ocr_txt}")
            return text_output("\n".join(fallback))

    return text_output(f"Não consegui descrever a tela.\n\n{ctx}", is_error=True)


def call_local_datetime(_args):
    now = datetime.now().astimezone()
    days = [
        "segunda-feira",
        "terça-feira",
        "quarta-feira",
        "quinta-feira",
        "sexta-feira",
        "sábado",
        "domingo",
    ]
    day_name = days[now.weekday()]
    return text_output(
        f"{day_name}, {now.strftime('%d/%m/%Y %H:%M:%S %Z (%z)')}"
    )


def call_system_status(_args):
    lines = []
    now = datetime.now().astimezone()
    lines.append(f"Data/hora: {now.strftime('%d/%m/%Y %H:%M:%S %Z')}")

    try:
        uptime_secs = float(Path("/proc/uptime").read_text().split()[0])
        hours, rem = divmod(int(uptime_secs), 3600)
        mins = rem // 60
        lines.append(f"Ligado há: {hours}h {mins}min")
    except Exception:
        pass

    try:
        load1, load5, load15 = os.getloadavg()
        cpus = os.cpu_count() or 1
        lines.append(f"CPU: {cpus} núcleos, carga (1/5/15 min): {load1:.2f} / {load5:.2f} / {load15:.2f}")
    except Exception:
        pass

    try:
        meminfo = {}
        for line in Path("/proc/meminfo").read_text().splitlines():
            key, _, rest = line.partition(":")
            meminfo[key] = int(rest.strip().split()[0])
        total_gb = meminfo["MemTotal"] / (1024 * 1024)
        avail_gb = meminfo["MemAvailable"] / (1024 * 1024)
        used_gb = total_gb - avail_gb
        pct = (used_gb / total_gb * 100) if total_gb else 0
        lines.append(f"RAM: {used_gb:.1f} GB usados de {total_gb:.1f} GB ({pct:.0f}%)")
    except Exception:
        pass

    try:
        usage = shutil.disk_usage("/")
        used_gb = usage.used / (1024 ** 3)
        total_gb = usage.total / (1024 ** 3)
        pct = usage.used / usage.total * 100 if usage.total else 0
        lines.append(f"Disco raiz: {used_gb:.1f} GB usados de {total_gb:.1f} GB ({pct:.0f}%)")
    except Exception:
        pass

    return text_output("\n".join(lines))


def call_media_control(args):
    action = args.get("action", "status")
    cmd_map = {
        "play_pause": ["playerctl", "play-pause"],
        "next": ["playerctl", "next"],
        "previous": ["playerctl", "previous"],
        "stop": ["playerctl", "stop"],
    }
    if action in cmd_map:
        res = run(cmd_map[action], timeout=5)
        if res.returncode != 0:
            return text_output("Nenhum player de mídia ativo encontrado.", is_error=True)

    status = run(["playerctl", "status"], timeout=5)
    if status.returncode != 0:
        return text_output("Nenhuma mídia tocando no momento.")
    meta = run(
        ["playerctl", "metadata", "--format", "{{playerName}} | {{artist}} — {{title}}"],
        timeout=5,
    )
    info = meta.stdout.decode(errors="replace").strip() if meta.returncode == 0 else ""
    st = status.stdout.decode(errors="replace").strip()
    return text_output(f"Estado: {st}" + (f"\nMídia: {info}" if info else ""))


def sink_volume():
    res = run(["wpctl", "get-volume", "@DEFAULT_AUDIO_SINK@"], timeout=5)
    if res.returncode != 0:
        return None
    return res.stdout.decode(errors="replace").strip()


def call_audio_control(args):
    action = args.get("action", "get")
    if action == "set":
        percent = args.get("percent")
        if percent is None:
            return text_output("Informe o valor 'percent' (0 a 100).", is_error=True)
        pct = max(0, min(100, int(percent)))
        res = run(["wpctl", "set-volume", "@DEFAULT_AUDIO_SINK@", f"{pct}%"], timeout=5)
        if res.returncode != 0:
            return text_output("Falha ao ajustar o volume.", is_error=True)
    elif action == "toggle_mute":
        res = run(["wpctl", "set-mute", "@DEFAULT_AUDIO_SINK@", "toggle"], timeout=5)
        if res.returncode != 0:
            return text_output("Falha ao alternar mudo.", is_error=True)
    vol = sink_volume()
    if not vol:
        return text_output("Não foi possível consultar o volume.", is_error=True)
    return text_output(vol)


def _describe_image_bytes(img_bytes, mime="image/png", prompt="Descreva detalhadamente esta imagem/print copiado pelo usuário e transcreva textos relevantes."):
    runtime_dir = os.environ.get("XDG_RUNTIME_DIR") or "/tmp"
    with tempfile.TemporaryDirectory(prefix="airi-clip-img-", dir=runtime_dir) as tmp:
        ext = ".jpg" if "jpeg" in mime else (".webp" if "webp" in mime else ".png")
        raw_path = os.path.join(tmp, f"clip{ext}")
        jpg_path = os.path.join(tmp, "clip.jpg")
        Path(raw_path).write_bytes(img_bytes)

        ocr_proc = subprocess.Popen(
            ["tesseract", raw_path, "stdout", "-l", "por+eng", "--psm", "3"],
            stdout=subprocess.PIPE,
            stderr=subprocess.DEVNULL,
            text=False,
        )
        conv = run(
            ["ffmpeg", "-y", "-v", "error", "-i", raw_path, "-vf", "scale='min(1440,iw)':-2", "-q:v", "4", jpg_path],
            timeout=15,
        )
        send_path = jpg_path if (conv.returncode == 0 and os.path.isfile(jpg_path)) else raw_path
        send_mime = "image/jpeg" if send_path == jpg_path else mime
        image_b64 = base64.b64encode(Path(send_path).read_bytes()).decode("ascii")

        payload = json.dumps({"image_b64": image_b64, "mime": send_mime, "prompt": prompt}).encode("utf-8")
        req = urllib.request.Request(
            VISION_URL,
            data=payload,
            headers={"Content-Type": "application/json"},
            method="POST",
        )
        ocr_txt = ""
        try:
            with urllib.request.urlopen(req, timeout=75) as resp:
                data = json.loads(resp.read().decode("utf-8", errors="replace"))
            desc = (data.get("description") or "").strip()
        except Exception as exc:
            desc = f"(Visão local indisponível: {exc})"
        try:
            out_b, _ = ocr_proc.communicate(timeout=15)
            if ocr_proc.returncode == 0 and out_b:
                ocr_txt = re.sub(r"\n{3,}", "\n\n", out_b.decode(errors="replace").strip())[:2200]
        except Exception:
            try:
                ocr_proc.kill()
            except Exception:
                pass
        parts = ["[Imagem/Print da área de transferência]"]
        if desc:
            parts.append(desc)
        if ocr_txt:
            parts.append(f"[Texto lido na imagem (OCR)]\n{ocr_txt}")
        return text_output("\n\n".join(parts))


def call_clipboard(_args):
    types_res = run(["wl-paste", "--list-types"], timeout=5)
    if types_res.returncode != 0:
        return text_output("A área de transferência está vazia.")
    types = [t.strip() for t in types_res.stdout.decode(errors="replace").splitlines() if t.strip()]
    # Se o usuário copiou um print/imagem, analisa direto com Qwen3-VL (RX 5500 XT) + OCR!
    img_type = next(
        (t for t in ("image/png", "image/jpeg", "image/webp") if t in types),
        next((t for t in types if t.startswith("image/")), None),
    )
    text_types = [t for t in types if t.startswith("text/") or t == "UTF8_STRING"]
    if img_type and not any(t in ("text/plain;charset=utf-8", "text/plain", "UTF8_STRING") for t in text_types):
        img_res = run(["wl-paste", "--type", img_type], timeout=8)
        if img_res.returncode == 0 and img_res.stdout:
            return _describe_image_bytes(img_res.stdout, mime=img_type)
        return text_output("A área de transferência contém uma imagem, mas não consegui lê-la.", is_error=True)
    if not text_types:
        return text_output("A área de transferência não contém texto nem imagem legível.")
    preferred = next(
        (
            item
            for item in text_types
            if item in ("text/plain;charset=utf-8", "text/plain", "UTF8_STRING")
        ),
        text_types[0],
    )
    result = run(["wl-paste", "--no-newline", "--type", preferred], timeout=5)
    if result.returncode != 0:
        return text_output("A área de transferência está vazia.")
    text = result.stdout.decode(errors="replace")
    if len(text) > 6000:
        text = text[:6000] + "\n[texto truncado]"
    return text_output(text if text else "A área de transferência está vazia.")


def call_notify(args):
    title = str(args.get("title", "Iru"))[:200]
    body = str(args.get("body", ""))[:1000]
    result = run(["notify-send", "-a", "Iru", title, body], timeout=5)
    if result.returncode != 0:
        return text_output(
            result.stderr.decode(errors="replace").strip()
            or "Não consegui mostrar a notificação.",
            is_error=True,
        )
    return text_output("Notificação enviada.")


def call_screen_ocr(args):
    which = args.get("which", "all")
    geometry, _ = _geometry_for(which)

    runtime_dir = os.environ.get("XDG_RUNTIME_DIR") or "/tmp"
    with tempfile.TemporaryDirectory(prefix="airi-ocr-", dir=runtime_dir) as tmp:
        image = os.path.join(tmp, "screen.png")
        grim_cmd = ["grim"]
        if geometry:
            grim_cmd += ["-g", geometry]
        grim_cmd.append(image)
        cap = run(grim_cmd, timeout=15)
        if cap.returncode != 0:
            return text_output(
                cap.stderr.decode(errors="replace").strip()
                or "Não consegui capturar a tela.",
                is_error=True,
            )
        ocr = run(
            ["tesseract", image, "stdout", "-l", "por+eng", "--psm", "3"],
            timeout=45,
        )
        if ocr.returncode != 0:
            return text_output(
                ocr.stderr.decode(errors="replace").strip()
                or "O OCR falhou.",
                is_error=True,
            )
        text = ocr.stdout.decode(errors="replace").strip()
        if len(text) > 4000:
            text = text[:4000] + "\n[texto truncado]"
        return text_output(text if text else "Nenhum texto reconhecido na tela.")


def _spawn_detached(cmd):
    # Usa systemd-run --user para herdar 100% do ambiente gráfico do WildOS/Umbriel
    # (tema escuro QT_QPA_PLATFORMTHEME=umbriel, GTK_THEME, XDG_CONFIG_DIRS e DRI_PRIME=RX 7600),
    # evitando que apps como o Dolphin abram brancos/sem tema.
    sd_run = shutil.which("systemd-run")
    if sd_run:
        r = subprocess.run(
            [sd_run, "--user", "--no-block", "--collect", "--", *cmd],
            stdin=subprocess.DEVNULL,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            timeout=5,
        )
        if r.returncode == 0:
            return
    subprocess.Popen(
        cmd,
        stdin=subprocess.DEVNULL,
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
        start_new_session=True,
    )


def _open_in_browser(url):
    browser = shutil.which("google-chrome-stable") or shutil.which("xdg-open")
    if not browser:
        raise RuntimeError("Nenhum navegador (google-chrome-stable/xdg-open) encontrado no PATH.")
    _spawn_detached([browser, url])


def call_play_youtube(args):
    query = str(args.get("query", "") or "").strip()
    if not query:
        return text_output("Informe o que buscar no YouTube (query).", is_error=True)
    pause_current = args.get("pause_current", True)
    if pause_current:
        try:
            run(["playerctl", "pause"], timeout=3)
        except Exception:
            pass

    res = run(
        [
            "yt-dlp",
            "--no-playlist",
            "--skip-download",
            "--no-warnings",
            "--print",
            "%(id)s\t%(title)s\t%(uploader)s",
            f"ytsearch1:{query}",
        ],
        timeout=20,
    )
    if res.returncode == 0:
        line = next((l.strip() for l in res.stdout.decode(errors="replace").splitlines() if l.strip()), "")
        if "\t" in line:
            parts = line.split("\t")
            vid = parts[0].strip()
            title = parts[1].strip() if len(parts) > 1 else query
            channel = parts[2].strip() if len(parts) > 2 else ""
            if vid:
                url = f"https://www.youtube.com/watch?v={vid}"
                _open_in_browser(url)
                info = f"Solicitei ao navegador abrir no YouTube: {title}"
                if channel:
                    info += f" — {channel}"
                info += f"\nURL: {url}"
                return text_output(info + "\nConfira com see_screen se a página e a reprodução apareceram.")

    # Fallback: abre diretamente a página de resultados no YouTube
    search_url = "https://www.youtube.com/results?search_query=" + urllib.parse.quote_plus(query)
    _open_in_browser(search_url)
    return text_output(f"Solicitei a busca no YouTube para '{query}': {search_url}. Confira com see_screen.")


def _resolve_target_monitor(spec):
    """Resolve apelidos de monitor ('principal', 'secundario', 'segundo', 'esquerdo', 'direito', 'outro')."""
    s = _norm_ocr(spec or "")
    if not s or s in ("current", "atual", "focused", "foco"):
        return None, ""
    outputs = _get_outputs()
    if not outputs:
        return None, ""
    left_out = outputs[0]
    right_out = outputs[-1]
    if s in ("principal", "direito", "direita", "right", "monitor1", "monitor 1", "m1", "1", "7600", "rx7600"):
        return right_out, "Principal / Direito"
    if s in ("secundario", "segundo", "esquerdo", "esquerda", "left", "monitor2", "monitor 2", "m2", "2", "5500", "rx5500"):
        return left_out, "Secundário / Esquerdo"
    if s in ("outro", "other", "oposto"):
        if len(outputs) == 2:
            try:
                wres = run(["umbriel", "windows", "--json"], timeout=3)
                if wres.returncode == 0:
                    wins = json.loads(wres.stdout.decode(errors="replace"))
                    airi_win = next(
                        (w for w in wins if (w.get("app_id") or "").lower() == "ai-moeru-airi" and w.get("visible") and w.get("output")),
                        None,
                    )
                    if airi_win:
                        airi_out = airi_win["output"]
                        other = next((o for o in outputs if o.get("name") != airi_out), None)
                        if other:
                            return other, "Secundário / Esquerdo" if other is left_out else "Principal / Direito"
            except Exception:
                pass
        other = _select_output("other", outputs)
        if other:
            return other, "Secundário / Esquerdo" if other is left_out else "Principal / Direito"
        return None, ""
    for o in outputs:
        if (o.get("name") or "").lower() == s:
            lbl = "Secundário / Esquerdo" if o is left_out else "Principal / Direito"
            return o, lbl
    return None, ""


def _prepare_target_output_ws(monitor="", workspace=None):
    """Foca o monitor escolhido (e troca para a workspace 1..5 se informada; caso contrário usa a workspace ativa dele)."""
    target_out, mon_label = _resolve_target_monitor(monitor)
    outputs = _get_outputs()
    out_name = (target_out or {}).get("name") or ""
    if target_out and outputs:
        if out_name == outputs[0].get("name"):
            run(["umbriel", "msg", "output-focus-left"], timeout=4)
        elif out_name == outputs[-1].get("name"):
            run(["umbriel", "msg", "output-focus-right"], timeout=4)
        time.sleep(0.12)
    ws_note = ""
    if workspace is not None and str(workspace).strip():
        try:
            ws_num = max(1, min(5, int(workspace)))
            cmd = ["umbriel", "msg", "workspace-switch", "--index", str(ws_num)]
            if out_name:
                cmd.extend(["--output", out_name])
            run(cmd, timeout=4)
            time.sleep(0.15)
            ws_note = f", ws {ws_num}"
        except ValueError:
            pass
    elif out_name:
        wss = _get_workspaces()
        act = next((ws for ws in wss if ws.get("output") == out_name and ws.get("active")), None)
        if act and act.get("index"):
            ws_note = f", ws {act['index']} (ativa)"
    if mon_label:
        return f" no monitor {mon_label} ({out_name}{ws_note})"
    if ws_note:
        return f" ({ws_note.lstrip(', ')})"
    return ""


def _snapshot_window_ids():
    try:
        res = run(["umbriel", "windows", "--json"], timeout=3)
        if res.returncode == 0:
            return {w.get("id") for w in json.loads(res.stdout.decode(errors="replace")) if w.get("id")}
    except Exception:
        pass
    return set()


def _ensure_new_window_on_target(before_ids, monitor="", workspace=None):
    """Se o compositor abriu a janela recém-criada no monitor errado, move ela imediatamente para o monitor/workspace alvo."""
    target_out, _ = _resolve_target_monitor(monitor)
    outputs = _get_outputs()
    out_name = (target_out or {}).get("name") or ""
    if not out_name and workspace is None:
        return
    try:
        res = run(["umbriel", "windows", "--json"], timeout=4)
        if res.returncode != 0:
            return
        wins = json.loads(res.stdout.decode(errors="replace"))
    except Exception:
        return
    new_wins = [
        w for w in wins
        if w.get("id") and w.get("id") not in before_ids and (w.get("app_id") or "").lower() != "ai-moeru-airi"
    ]
    if not new_wins:
        return
    w = new_wins[-1]
    if out_name and w.get("output") != out_name and outputs:
        run(["umbriel", "msg", "window-focus", w["id"]], timeout=4)
        time.sleep(0.08)
        move_cmd = "window-move-to-output-left" if out_name == outputs[0].get("name") else "window-move-to-output-right"
        run(["umbriel", "msg", move_cmd], timeout=4)
        time.sleep(0.12)
    if workspace is not None and str(workspace).strip():
        try:
            ws_num = max(1, min(5, int(workspace)))
            run(["umbriel", "msg", "window-focus", w["id"]], timeout=4)
            cmd = ["umbriel", "msg", "window-move-to-workspace", "--index", str(ws_num)]
            if out_name:
                cmd.extend(["--output", out_name])
            run(cmd, timeout=4)
        except ValueError:
            pass


def call_open_url(args):
    url = str(args.get("url", "") or "").strip()
    parsed = urllib.parse.urlparse(url)
    if parsed.scheme not in ("http", "https") or not parsed.netloc:
        return text_output("URL inválida: use um endereço completo começando com http:// ou https://.", is_error=True)
    monitor = str(args.get("monitor", "") or "").strip()
    workspace = args.get("workspace")
    where = _prepare_target_output_ws(monitor, workspace) if (monitor or workspace is not None) else ""
    before = _ui_state()
    _open_in_browser(url)
    evidence, verification = _verify_ui(before)
    return text_output(f"Abertura solicitada ao navegador{where}: {url}. {evidence}", verification=verification)


def _find_desktop_exec(query):
    q = query.strip().lower()
    if not q:
        return None, None
    app_dirs = [
        Path.home() / ".local/share/applications",
        Path("/run/current-system/sw/share/applications"),
    ]
    best = None
    for d in app_dirs:
        if not d.is_dir():
            continue
        for f in sorted(d.glob("*.desktop")):
            try:
                text = f.read_text(errors="ignore")
            except Exception:
                continue
            in_entry = False
            name = exec_line = None
            no_display = False
            for line in text.splitlines():
                s = line.strip()
                if s.startswith("["):
                    in_entry = s == "[Desktop Entry]"
                    continue
                if not in_entry:
                    continue
                if s.startswith("Name=") and name is None:
                    name = s.split("=", 1)[1].strip()
                elif s.startswith("Exec=") and exec_line is None:
                    exec_line = s.split("=", 1)[1].strip()
                elif s == "NoDisplay=true":
                    no_display = True
            if no_display or not exec_line:
                continue
            hay = f"{f.stem} {name or ''}".lower()
            if q == (name or "").lower() or q == f.stem.lower():
                best = (name or f.stem, exec_line)
                break
            if q in hay and best is None:
                best = (name or f.stem, exec_line)
        if best and best[0].lower() == q:
            break
    if not best:
        return None, None
    try:
        tokens = [
            tok for tok in shlex.split(best[1])
            if not re.fullmatch(r"%[fFuUdDnNickvm]", tok)
        ]
    except Exception:
        return None, None
    return (best[0], tokens) if tokens else (None, None)


FOLDER_SHORTCUTS = {
    "downloads": "~/Downloads",
    "download": "~/Downloads",
    "documentos": "~/Documentos",
    "documents": "~/Documentos",
    "imagens": "~/Imagens",
    "pictures": "~/Imagens",
    "videos": "~/Vídeos",
    "vídeos": "~/Vídeos",
    "gravacoes": "~/Vídeos/Gravações",
    "gravações": "~/Vídeos/Gravações",
    "home": "~",
    "nix-conf": "~/nix-conf",
    "desktop": "~/Desktop",
}


def call_launch_app(args):
    app = str(args.get("app", "") or "").strip()
    if not app:
        return text_output("Informe o nome do aplicativo.", is_error=True)
    monitor = str(args.get("monitor", "") or "").strip()
    workspace = args.get("workspace")
    raw_path = str(args.get("path", "") or "").strip()
    extra_args = []
    if raw_path:
        mapped = FOLDER_SHORTCUTS.get(raw_path.lower(), raw_path)
        extra_args.append(os.path.expanduser(mapped))
    where = _prepare_target_output_ws(monitor, workspace) if (monitor or workspace is not None) else ""
    cmd = ALLOWED_APPS.get(app.lower())
    if cmd:
        exe = shutil.which(cmd[0])
        if not exe:
            return text_output(f"Executável '{cmd[0]}' não encontrado no sistema.", is_error=True)
        found_name, tokens = app, cmd
    else:
        found_name, tokens = _find_desktop_exec(app)
        if not tokens:
            return text_output(f"Não encontrei nenhum aplicativo instalado parecido com '{app}'.", is_error=True)
        exe = tokens[0] if os.path.isabs(tokens[0]) else shutil.which(tokens[0])
        if not exe or not os.path.exists(exe):
            return text_output(f"Aplicativo '{found_name}' encontrado, mas executável '{tokens[0]}' indisponível.", is_error=True)
    before_ids = _snapshot_window_ids()
    before = _ui_state()
    _spawn_detached([exe, *tokens[1:], *extra_args])
    evidence, verification = _verify_ui(before, delay=2.5)
    if monitor or workspace is not None:
        _ensure_new_window_on_target(before_ids, monitor, workspace)
    label = found_name + (f" ({extra_args[0]})" if extra_args else "")
    return text_output(f"Solicitei iniciar {label}{where}. {evidence}", verification=verification)


def call_focus_window(args):
    query = str(args.get("query", "") or "").strip().lower()
    if not query:
        return text_output("Informe parte do nome ou título da janela.", is_error=True)
    res = run(["umbriel", "windows", "--json"], timeout=4)
    if res.returncode != 0:
        return text_output("Não consegui listar as janelas no Umbriel.", is_error=True)
    try:
        wins = json.loads(res.stdout.decode(errors="replace"))
    except Exception:
        return text_output("Falha ao ler lista de janelas.", is_error=True)

    match = None
    # Prefere janelas já visíveis na tela quando há múltiplas do mesmo app (ex.: 2 janelas do Chrome).
    wins_ordered = sorted(wins, key=lambda item: (0 if item.get("visible") else 1))
    for w in wins_ordered:
        app_id = (w.get("app_id") or "").lower()
        title = (w.get("title") or "").lower()
        if app_id == "ai-moeru-airi" and "airi" not in query:
            continue
        if _match_window_query(query, app_id, title):
            match = w
            break
    if not match or not match.get("id"):
        return text_output(f"Nenhuma janela aberta corresponde a '{query}'.", is_error=True)

    win_out = match.get("output") or ""
    win_ws_id = match.get("workspace") or ""
    ws_label = ""
    if win_ws_id and win_out:
        target_ws = next((ws for ws in _get_workspaces() if ws.get("id") == win_ws_id), None)
        if target_ws and target_ws.get("index"):
            ws_label = f", ws {target_ws['index']}"
            if not match.get("visible"):
                run(
                    ["umbriel", "msg", "workspace-switch", "--index", str(target_ws["index"]), "--output", win_out],
                    timeout=4,
                )
                time.sleep(0.18)

    foc = run(["umbriel", "msg", "window-focus", str(match["id"])], timeout=4)
    if foc.returncode != 0:
        return text_output("Não consegui focar a janela.", is_error=True)
    return text_output(f"Janela focada e visível: {match.get('title') or match.get('app_id')} ({win_out}{ws_label})")


def call_close_window(args):
    query = str(args.get("query", "") or "").strip().lower()
    if not query:
        return text_output("Informe parte do nome ou título da janela a fechar.", is_error=True)
    res = run(["umbriel", "windows", "--json"], timeout=4)
    if res.returncode != 0:
        return text_output("Não consegui listar as janelas no Umbriel.", is_error=True)
    try:
        wins = json.loads(res.stdout.decode(errors="replace"))
    except Exception:
        return text_output("Falha ao ler lista de janelas.", is_error=True)

    match = None
    for w in wins:
        app_id = (w.get("app_id") or "").lower()
        title = (w.get("title") or "").lower()
        if app_id == "ai-moeru-airi" and "airi" not in query:
            continue
        if query in f"{app_id} {title}":
            match = w
            break
    if not match or not match.get("id"):
        return text_output(f"Nenhuma janela aberta corresponde a '{query}'.", is_error=True)

    cl = run(["umbriel", "msg", "window-close", str(match["id"])], timeout=4)
    if cl.returncode != 0:
        return text_output("Não consegui fechar a janela.", is_error=True)
    return text_output(f"Janela fechada: {match.get('title') or match.get('app_id')}")


def call_desktop_action(args):
    action = str(args.get("action", "") or "").strip()
    value = str(args.get("value", "") or "").strip()

    umbriel_msgs = {
        "cheatsheet": (["umbriel", "msg", "cheatsheet-toggle"], "Guia de atalhos (Super+Shift+H) alternado."),
        "overview": (["umbriel", "msg", "overview-toggle"], "Visão geral dos espaços alternada."),
        "workspace_next": (["umbriel", "msg", "workspace-next"], "Avancei para a próxima workspace."),
        "workspace_prev": (["umbriel", "msg", "workspace-previous"], "Voltei para a workspace anterior."),
        "show_desktop": (["umbriel", "msg", "workspace-toggle-show-desktop"], "Alternado mostrar área de trabalho."),
    }
    if action in umbriel_msgs:
        cmd, msg = umbriel_msgs[action]
        r = run(cmd, timeout=5)
        if r.returncode != 0:
            return text_output(r.stderr.decode(errors="replace").strip() or f"Falha em {action}.", is_error=True)
        return text_output(msg)

    if action == "workspace_switch":
        if not value.isdigit() or not (1 <= int(value) <= 5):
            return text_output("Informe value de '1' a '5' para workspace_switch (cada monitor tem 5 workspaces).", is_error=True)
        r = run(["umbriel", "msg", "workspace-switch", "--index", value], timeout=5)
        if r.returncode != 0:
            return text_output("Não consegui trocar para essa workspace.", is_error=True)
        return text_output(f"Troquei para a workspace {value}.")

    if action == "move_window_workspace":
        parts = [p.strip() for p in value.split(":") if p.strip()]
        if not parts:
            return text_output("Informe value como '2', 'other:2', 'left:3' ou 'chrome:other:2'.", is_error=True)
        ws_idx = parts[-1]
        if not ws_idx.isdigit() or not (1 <= int(ws_idx) <= 5):
            return text_output("O número da workspace precisa ser de '1' a '5'.", is_error=True)
        mon_spec = ""
        win_query = ""
        if len(parts) == 2:
            if parts[0].lower() in ("other", "outro", "left", "esquerda", "right", "direita", "current", "atual"):
                mon_spec = parts[0].lower()
            else:
                win_query = parts[0]
        elif len(parts) >= 3:
            win_query = parts[0]
            mon_spec = parts[1].lower()

        res_w = run(["umbriel", "windows", "--json"], timeout=4)
        wins = []
        if res_w.returncode == 0:
            try:
                wins = json.loads(res_w.stdout.decode(errors="replace"))
            except Exception:
                wins = []

        target_win = None
        if win_query:
            q = win_query.lower()
            for w in wins:
                app_id = (w.get("app_id") or "").lower()
                title = (w.get("title") or "").lower()
                if app_id == "ai-moeru-airi" and "airi" not in q:
                    continue
                if q in f"{app_id} {title}":
                    target_win = w
                    break
            if not target_win or not target_win.get("id"):
                return text_output(f"Nenhuma janela aberta corresponde a '{win_query}'.", is_error=True)
            fc = run(["umbriel", "msg", "window-focus", str(target_win["id"])], timeout=4)
            if fc.returncode != 0:
                return text_output("Não consegui focar a janela antes de mover.", is_error=True)
            time.sleep(0.08)
        else:
            for w in wins:
                if w.get("focused"):
                    target_win = w
                    break

        target_out = ""
        if mon_spec and mon_spec not in ("current", "atual"):
            outs_sorted = _get_outputs()
            cur_out = (target_win or {}).get("output") or ""
            if not cur_out:
                for o in outs_sorted:
                    if o.get("focused"):
                        cur_out = o.get("name", "")
                        break
            if mon_spec in ("left", "esquerda", "esquerdo", "secundario", "secundário", "segundo", "m2", "monitor2") and outs_sorted:
                target_out = outs_sorted[0].get("name", "")
            elif mon_spec in ("right", "direita", "direito", "principal", "m1", "monitor1") and outs_sorted:
                target_out = outs_sorted[-1].get("name", "")
            elif mon_spec in ("other", "outro", "oposto"):
                for o in outs_sorted:
                    if o.get("name") and o.get("name") != cur_out:
                        target_out = o["name"]
                        break

        cmd = ["umbriel", "msg", "window-move-to-workspace", "--index", ws_idx]
        if target_out:
            cmd.extend(["--output", target_out])
        r = run(cmd, timeout=5)
        if r.returncode != 0:
            return text_output(r.stderr.decode(errors="replace").strip() or "Não consegui mover a janela para essa workspace.", is_error=True)
        lbl = (target_win or {}).get("title") or (target_win or {}).get("app_id") or "Janela focada"
        dest = f"workspace {ws_idx}" + (f" no monitor {target_out}" if target_out else "")
        return text_output(f"{lbl} movida para a {dest}.")

    move_monitor_msgs = {
        "move_window_other_monitor": ("window-move-to-output-next", "o outro monitor"),
        "move_window_left_monitor": ("window-move-to-output-left", "o monitor da esquerda"),
        "move_window_right_monitor": ("window-move-to-output-right", "o monitor da direita"),
    }
    if action in move_monitor_msgs:
        umbriel_action, dest_label = move_monitor_msgs[action]
        moved_label = "Janela focada"
        if value:
            q = value.lower()
            if any(k in q for k in ("airi", "iru", "hu tao", "hutao", "teto", "suzume", "você", "voce", "si mesma", "avatar")):
                exe = shutil.which("wildos-airi")
                if exe:
                    r = run([exe, "move-monitor"], timeout=6)
                    if r.returncode == 0:
                        return text_output(f"AIRI (avatar + chat) movida para {dest_label}.")
            res = run(["umbriel", "windows", "--json"], timeout=4)
            if res.returncode != 0:
                return text_output("Não consegui listar as janelas no Umbriel.", is_error=True)
            try:
                wins = json.loads(res.stdout.decode(errors="replace"))
            except Exception:
                return text_output("Falha ao ler lista de janelas.", is_error=True)
            match = None
            for w in wins:
                app_id = (w.get("app_id") or "").lower()
                title = (w.get("title") or "").lower()
                if app_id == "ai-moeru-airi" and "airi" not in q:
                    continue
                if _match_window_query(q, app_id, title):
                    match = w
                    break
            if not match or not match.get("id"):
                return text_output(f"Nenhuma janela aberta corresponde a '{value}'.", is_error=True)
            if not match.get("visible") and match.get("workspace") and match.get("output"):
                target_ws = next((ws for ws in _get_workspaces() if ws.get("id") == match["workspace"]), None)
                if target_ws and target_ws.get("index"):
                    run(
                        ["umbriel", "msg", "workspace-switch", "--index", str(target_ws["index"]), "--output", match["output"]],
                        timeout=4,
                    )
                    time.sleep(0.12)
            fc = run(["umbriel", "msg", "window-focus", str(match["id"])], timeout=4)
            if fc.returncode != 0:
                return text_output("Não consegui focar a janela antes de mover.", is_error=True)
            time.sleep(0.08)
            moved_label = match.get("title") or match.get("app_id") or value
        r = run(["umbriel", "msg", umbriel_action], timeout=5)
        if r.returncode != 0:
            return text_output(r.stderr.decode(errors="replace").strip() or "Não consegui mover a janela.", is_error=True)
        return text_output(f"{moved_label} movida para {dest_label}.")

    detached_cmds = {
        "rofi": (["wildos-rofi", "-show", "drun"], "Menu de apps (Rofi) aberto."),
        "wallpaper": (["wildos-wallpaper-pick"], "Seletor de wallpaper aberto."),
        "screenshot": (["wildos-screenshot", "full"], "Captura de tela realizada."),
        "audio_panel": (["wildos-panel", "audio"], "Painel de áudio da Waybar aberto."),
        "network_panel": (["wildos-panel", "network"], "Painel de redes da Waybar aberto."),
        "system_panel": (["wildos-panel", "system"], "Painel de sistema (CPU/GPU/RAM/Discos) da Waybar aberto."),
        "clipboard_panel": (["wildos-clipboard"], "Histórico do clipboard da Waybar aberto."),
        "notifications_panel": (["swaync-client", "-t", "-sw"], "Central de notificações da Waybar alternada."),
        "perf_menu": (["wildos-perf", "menu"], "Menu de perfil de desempenho da Waybar aberto."),
        "perf_toggle": (["wildos-perf", "toggle"], "Perfil de desempenho alternado."),
        "opencode_menu": (["wildos-opencode", "menu"], "Menu de agentes IA / OpenCode / Antigravity da Waybar aberto."),
        "power_menu": (["wildos-power-menu"], "Menu de energia (Desligar/Reiniciar/Suspender) aberto."),
        "system_poweroff": (["systemctl", "poweroff"], "Desligando o PC a pedido direto do Kevin."),
        "system_reboot": (["systemctl", "reboot"], "Reiniciando o PC a pedido direto do Kevin."),
        "toggle_airi": (["wildos-airi", "toggle"], "AIRI minimizada/alternada (Super+Alt+A)."),
        "bluetooth_toggle": (["wildos-bluetooth", "toggle"], "Bluetooth alternado."),
        "nightlight_toggle": (["wildos-nightlight", "toggle"], "Luz noturna alternada."),
        "record_start": (["gravar-iniciar"], "Gravação de tela iniciada (monitor 75 Hz RX 7600)."),
        "record_stop": (["gravar-parar"], "Gravação de tela finalizada e salva."),
    }
    if action in detached_cmds:
        cmd, msg = detached_cmds[action]
        exe = shutil.which(cmd[0])
        if not exe:
            return text_output(f"Comando '{cmd[0]}' não encontrado.", is_error=True)
        if action.endswith("_panel") or action.endswith("_menu") or action in ("rofi", "wallpaper"):
            before = _ui_state()
            _spawn_detached([exe, *cmd[1:]])
            evidence, verification = _verify_ui(before)
            return text_output(f"Comando de interface '{action}' enviado. {evidence}", verification=verification)
        _spawn_detached([exe, *cmd[1:]])
        return text_output(msg)

    return text_output(f"Ação desconhecida: {action}", is_error=True)


def _memory_conn():
    MEMORY_DB.parent.mkdir(parents=True, exist_ok=True)
    is_new = not MEMORY_DB.exists()
    conn = sqlite3.connect(str(MEMORY_DB), timeout=10)
    conn.row_factory = sqlite3.Row
    conn.execute("PRAGMA journal_mode=WAL")
    conn.execute("PRAGMA synchronous=NORMAL")
    conn.execute(
        """
        CREATE TABLE IF NOT EXISTS memories (
            key TEXT PRIMARY KEY,
            category TEXT NOT NULL DEFAULT 'geral',
            tags TEXT NOT NULL DEFAULT '',
            content TEXT NOT NULL,
            source TEXT NOT NULL DEFAULT 'airi',
            importance INTEGER NOT NULL DEFAULT 5,
            created_at TEXT NOT NULL,
            updated_at TEXT NOT NULL
        )
        """
    )
    conn.execute(
        """
        CREATE VIRTUAL TABLE IF NOT EXISTS memories_fts USING fts5(
            key, category, tags, content,
            content='memories', content_rowid='rowid'
        )
        """
    )
    conn.executescript(
        """
        CREATE TRIGGER IF NOT EXISTS memories_ai AFTER INSERT ON memories BEGIN
            INSERT INTO memories_fts(rowid, key, category, tags, content)
            VALUES (new.rowid, new.key, new.category, new.tags, new.content);
        END;
        CREATE TRIGGER IF NOT EXISTS memories_ad AFTER DELETE ON memories BEGIN
            INSERT INTO memories_fts(memories_fts, rowid, key, category, tags, content)
            VALUES ('delete', old.rowid, old.key, old.category, old.tags, old.content);
        END;
        CREATE TRIGGER IF NOT EXISTS memories_au AFTER UPDATE ON memories BEGIN
            INSERT INTO memories_fts(memories_fts, rowid, key, category, tags, content)
            VALUES ('delete', old.rowid, old.key, old.category, old.tags, old.content);
            INSERT INTO memories_fts(rowid, key, category, tags, content)
            VALUES (new.rowid, new.key, new.category, new.tags, new.content);
        END;
        """
    )
    if is_new:
        try:
            os.chmod(MEMORY_DB, 0o600)
        except OSError:
            pass
    # Migração automática única do airi-memory.json legado para o SQLite da AIRI.
    count = conn.execute("SELECT COUNT(*) FROM memories").fetchone()[0]
    if count == 0 and MEMORY_FILE.is_file():
        try:
            legacy = json.loads(MEMORY_FILE.read_text(encoding="utf-8"))
            if isinstance(legacy, dict) and legacy:
                now = datetime.now().astimezone().strftime("%Y-%m-%d %H:%M")
                for k, v in legacy.items():
                    txt = v.get("content", "") if isinstance(v, dict) else str(v)
                    ts = (v.get("updated_at") if isinstance(v, dict) else None) or now
                    cat = "sistema" if any(w in k.lower() for w in ("umbriel", "waybar", "sistema", "desktop", "monitor", "clicar", "microfone")) else ("jogos" if "jogar" in k.lower() else "geral")
                    conn.execute(
                        """
                        INSERT OR REPLACE INTO memories (key, category, tags, content, source, importance, created_at, updated_at)
                        VALUES (?, ?, '', ?, 'migrated_json', 8, ?, ?)
                        """,
                        (str(k)[:80], cat, str(txt)[:4000], ts, ts),
                    )
                conn.commit()
                conn.execute("PRAGMA wal_checkpoint(TRUNCATE)")
        except Exception:
            pass
    return conn


def call_memory(args):
    action = str(args.get("action", "list") or "list").strip().lower()
    key = str(args.get("key", "") or "").strip()
    content = str(args.get("content", "") or "").strip()
    category = str(args.get("category", "") or "").strip().lower()
    tags = str(args.get("tags", "") or "").strip()
    importance = max(1, min(10, int(args.get("importance", 5) or 5)))

    conn = _memory_conn()
    try:
        if action == "save":
            if not key or not content:
                return text_output("Informe 'key' e 'content' para salvar na memória.", is_error=True)
            k = key[:80]
            cat = (category or "geral")[:32]
            now = datetime.now().astimezone().strftime("%Y-%m-%d %H:%M")
            row = conn.execute("SELECT created_at FROM memories WHERE key = ?", (k,)).fetchone()
            created = row["created_at"] if row else now
            conn.execute(
                """
                INSERT INTO memories (key, category, tags, content, source, importance, created_at, updated_at)
                VALUES (?, ?, ?, ?, 'airi', ?, ?, ?)
                ON CONFLICT(key) DO UPDATE SET
                    category=excluded.category,
                    tags=excluded.tags,
                    content=excluded.content,
                    importance=excluded.importance,
                    updated_at=excluded.updated_at
                """,
                (k, cat, tags[:120], content[:4000], importance, created, now),
            )
            conn.commit()
            conn.execute("PRAGMA wal_checkpoint(TRUNCATE)")
            return text_output(f"Salvo no banco SQLite da AIRI [{cat}/{k}]: {content[:300]}")

        if action == "delete":
            if not key:
                return text_output("Informe 'key' para remover da memória.", is_error=True)
            cur = conn.execute("DELETE FROM memories WHERE key = ?", (key,))
            conn.commit()
            conn.execute("PRAGMA wal_checkpoint(TRUNCATE)")
            if cur.rowcount == 0:
                return text_output(f"Nota '{key}' não encontrada no banco de memória.", is_error=True)
            return text_output(f"Nota '{key}' removida do banco de memória.")

        if action == "export_json":
            rows = conn.execute(
                "SELECT key, category, tags, content, source, importance, created_at, updated_at FROM memories ORDER BY importance DESC, key ASC"
            ).fetchall()
            export_path = MEMORY_DB.parent / "memory-export.json"
            export_data = [dict(r) for r in rows]
            export_path.write_text(json.dumps(export_data, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
            return text_output(f"Exportadas {len(export_data)} memórias para {export_path}.")

        if action == "search":
            q = key or content
            if not q:
                return text_output("Informe um termo em 'key' para pesquisar na memória.", is_error=True)
            tokens = [re.sub(r'[^\wÀ-ÿ]', '', tok) for tok in q.split()]
            fts_q = " OR ".join(f'"{t}"*' for t in tokens if t)
            rows = []
            if fts_q:
                try:
                    rows = conn.execute(
                        """
                        SELECT m.key, m.category, m.tags, m.content, m.updated_at
                        FROM memories_fts f
                        JOIN memories m ON m.rowid = f.rowid
                        WHERE memories_fts MATCH ?
                        ORDER BY rank, m.importance DESC
                        LIMIT 15
                        """,
                        (fts_q,),
                    ).fetchall()
                except Exception:
                    rows = []
            if not rows:
                like = f"%{q}%"
                rows = conn.execute(
                    """
                    SELECT key, category, tags, content, updated_at
                    FROM memories
                    WHERE key LIKE ? OR category LIKE ? OR tags LIKE ? OR content LIKE ?
                    ORDER BY importance DESC, updated_at DESC
                    LIMIT 15
                    """,
                    (like, like, like, like),
                ).fetchall()
            if not rows:
                return text_output(f"Nenhuma lembrança encontrada para '{q}'.")
            lines = [f"- [{r['category']}] {r['key']} ({r['updated_at']}): {r['content']}" for r in rows]
            return text_output("\n".join(lines))

        # list
        sql = "SELECT key, category, tags, content, updated_at FROM memories"
        params = []
        where = []
        if category:
            where.append("category = ?")
            params.append(category)
        if key:
            where.append("(key LIKE ? OR content LIKE ? OR tags LIKE ?)")
            like = f"%{key}%"
            params.extend([like, like, like])
        if where:
            sql += " WHERE " + " AND ".join(where)
        sql += " ORDER BY importance DESC, key ASC"
        rows = conn.execute(sql, params).fetchall()
        if not rows:
            return text_output(
                f"Nenhuma lembrança encontrada para '{key or category}'."
                if (key or category)
                else "O banco de memória da AIRI ainda está vazio."
            )
        lines = [f"- [{r['category']}] {r['key']} ({r['updated_at']}): {r['content']}" for r in rows]
        return text_output("\n".join(lines))
    finally:
        conn.close()


KEYCODES = {
    "esc": 1, "escape": 1,
    "1": 2, "2": 3, "3": 4, "4": 5, "5": 6, "6": 7, "7": 8, "8": 9, "9": 10, "0": 11,
    "minus": 12, "equal": 13, "backspace": 14, "tab": 15,
    "q": 16, "w": 17, "e": 18, "r": 19, "t": 20, "y": 21, "u": 22, "i": 23, "o": 24, "p": 25,
    "enter": 28, "return": 28,
    "ctrl": 29, "control": 29,
    "a": 30, "s": 31, "d": 32, "f": 33, "g": 34, "h": 35, "j": 36, "k": 37, "l": 38,
    "shift": 42,
    "z": 44, "x": 45, "c": 46, "v": 47, "b": 48, "n": 49, "m": 50,
    "alt": 56, "space": 57,
    "f1": 59, "f2": 60, "f3": 61, "f4": 62, "f5": 63, "f6": 64,
    "f7": 65, "f8": 66, "f9": 67, "f10": 68, "f11": 87, "f12": 88,
    "home": 102, "up": 103, "pageup": 104, "left": 105, "right": 106,
    "end": 107, "down": 108, "pagedown": 109, "insert": 110, "delete": 111,
    "super": 125, "meta": 125, "mod": 125,
}


def _ydotool(*args):
    env = os.environ.copy()
    runtime = env.get("XDG_RUNTIME_DIR") or f"/run/user/{os.getuid()}"
    env.setdefault("YDOTOOL_SOCKET", os.path.join(runtime, ".ydotool_socket"))
    return subprocess.run(
        ["ydotool", *args],
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        timeout=10,
        env=env,
        text=False,
    )


def _send_key_combo(combo_str):
    parts = [p.strip().lower() for p in combo_str.split("+") if p.strip()]
    if not parts:
        return False, "Atalho vazio."
    codes = []
    for p in parts:
        code = KEYCODES.get(p)
        if code is None:
            return False, f"Tecla não reconhecida: '{p}'."
        codes.append(code)
    seq = [f"{c}:1" for c in codes] + [f"{c}:0" for c in reversed(codes)]
    res = _ydotool("key", *seq)
    if res.returncode != 0:
        err = res.stderr.decode(errors="replace").strip() or "falha no ydotool"
        return False, err
    return True, ""


def _wpctl_node_id(node_name):
    res = run(["pw-cli", "ls", "Node"], timeout=4)
    if res.returncode != 0:
        return None
    cur_id = None
    for line in res.stdout.decode(errors="replace").splitlines():
        m = re.match(r"\s*id\s+(\d+),", line)
        if m:
            cur_id = m.group(1)
            continue
        if cur_id and f'node.name = "{node_name}"' in line:
            return cur_id
    return None


def _wpctl_default_source_id():
    res = run(["wpctl", "inspect", "@DEFAULT_AUDIO_SOURCE@"], timeout=4)
    if res.returncode != 0:
        return None
    first = res.stdout.decode(errors="replace").splitlines()[:1]
    if not first:
        return None
    m = re.match(r"\s*id\s+(\d+),", first[0])
    return m.group(1) if m else None


def call_speak_to_mic(args):
    text = str(args.get("text", "") or "").strip()
    if not text:
        return text_output("Informe o texto que você quer falar no microfone virtual.", is_error=True)
    voice = str(args.get("voice", "jf_alpha") or "jf_alpha").strip()
    switch_default = bool(args.get("switch_default_mic", True))
    delay_ms = max(0, min(3000, int(args.get("delay_ms", 150) or 150)))

    voice_dir = Path(os.environ.get("AIRI_VOICE_DIR", str(Path.home() / ".local/share/airi-voice")))
    token_path = voice_dir / "token"
    if not token_path.is_file():
        return text_output("Token do servidor local de voz não encontrado.", is_error=True)
    token = token_path.read_text(encoding="utf-8").strip()

    mic_source_id = _wpctl_node_id("airi_mic_source")
    mic_sink_id = _wpctl_node_id("airi_mic_sink")
    if not mic_source_id or not mic_sink_id:
        return text_output(
            "Microfone virtual da Iru (airi-virtual-mic.service) não está ativo no PipeWire.",
            is_error=True,
        )

    payload = json.dumps({"model": "kokoro", "voice": voice, "input": text[:1500]}).encode("utf-8")
    req = urllib.request.Request(
        "http://127.0.0.1:17864/v1/audio/speech",
        data=payload,
        headers={
            "Content-Type": "application/json",
            "Authorization": f"Bearer {token}",
        },
        method="POST",
    )
    try:
        with urllib.request.urlopen(req, timeout=30) as resp:
            wav_bytes = resp.read()
    except Exception as exc:
        return text_output(f"Falha ao gerar áudio no servidor Kokoro: {exc}", is_error=True)

    prev_source_id = _wpctl_default_source_id() if switch_default else None
    runtime_dir = os.environ.get("XDG_RUNTIME_DIR") or "/tmp"
    try:
        if switch_default and mic_source_id:
            run(["wpctl", "set-default", mic_source_id], timeout=4)
        if delay_ms > 0:
            time.sleep(delay_ms / 1000.0)
        with tempfile.TemporaryDirectory(prefix="airi-vmic-", dir=runtime_dir) as tmp:
            wav_path = os.path.join(tmp, "speech.wav")
            Path(wav_path).write_bytes(wav_bytes)
            play = run(["pw-play", "--target", "airi_mic_sink", wav_path], timeout=60)
            if play.returncode != 0:
                err = play.stderr.decode(errors="replace").strip() or "falha no pw-play"
                return text_output(f"Falha ao tocar áudio no microfone virtual: {err}", is_error=True)
    finally:
        if switch_default and prev_source_id and prev_source_id != mic_source_id:
            run(["wpctl", "set-default", prev_source_id], timeout=4)

    return text_output(f"Falei no microfone virtual da Iru ('{voice}'): {text[:160]}")


def call_web_search(args):
    query = str(args.get("query", "") or "").strip()
    if not query:
        return text_output("Informe o termo de busca em 'query'.", is_error=True)
    max_results = max(1, min(8, int(args.get("max_results", 5) or 5)))
    ua = "Mozilla/5.0 (X11; Linux x86_64; rv:134.0) Gecko/20100101 Firefox/134.0"
    results = []

    # 1. DuckDuckGo HTML (grátis, sem chave de API, priorizando PT-BR)
    try:
        form = urllib.parse.urlencode({"q": query, "kl": "br-pt"}).encode("utf-8")
        req = urllib.request.Request(
            "https://html.duckduckgo.com/html/",
            data=form,
            headers={
                "User-Agent": ua,
                "Content-Type": "application/x-www-form-urlencoded",
                "Accept-Language": "pt-BR,pt;q=0.9,en;q=0.8",
            },
            method="POST",
        )
        with urllib.request.urlopen(req, timeout=12) as resp:
            page = resp.read().decode("utf-8", errors="replace")
        blocks = re.findall(
            r'<a[^>]*class="result__a"[^>]*href="([^"]+)"[^>]*>(.*?)</a>.*?'
            r'(?:<a[^>]*class="result__snippet"[^>]*>(.*?)</a>|<div[^>]*class="result__snippet"[^>]*>(.*?)</div>)?',
            page,
            flags=re.S,
        )
        for href, raw_title, s1, s2 in blocks:
            title = html.unescape(re.sub(r"<[^>]+>", "", raw_title)).strip()
            snippet = html.unescape(re.sub(r"<[^>]+>", "", s1 or s2 or "")).strip()
            url = html.unescape(href)
            m_uddg = re.search(r"[?&]uddg=([^&]+)", url)
            if m_uddg:
                url = urllib.parse.unquote(m_uddg.group(1))
            if not title or "duckduckgo.com/y.js" in url:
                continue
            results.append((title, url, snippet))
            if len(results) >= max_results:
                break
    except Exception:
        pass

    # 2. Fallback: Wikipedia PT API (caso DuckDuckGo bloqueie/fique lento)
    if not results:
        try:
            wiki_url = (
                "https://pt.wikipedia.org/w/api.php?"
                + urllib.parse.urlencode(
                    {
                        "action": "query",
                        "list": "search",
                        "srsearch": query,
                        "srlimit": str(max_results),
                        "format": "json",
                    }
                )
            )
            req = urllib.request.Request(wiki_url, headers={"User-Agent": "AIRI-WildOS/1.0"})
            with urllib.request.urlopen(req, timeout=10) as resp:
                data = json.loads(resp.read().decode("utf-8", errors="replace"))
            for item in (data.get("query") or {}).get("search") or []:
                title = item.get("title") or ""
                snip = html.unescape(re.sub(r"<[^>]+>", "", item.get("snippet") or "")).strip()
                url = f"https://pt.wikipedia.org/wiki/{urllib.parse.quote(title.replace(' ', '_'))}"
                if title:
                    results.append((title, url, snip))
        except Exception as exc:
            return text_output(f"Falha na busca web local: {exc}", is_error=True)

    if not results:
        return text_output(f"Nenhum resultado encontrado para '{query}'.")

    lines = [f"[Busca Web local — '{query}']"]
    for i, (title, url, snippet) in enumerate(results, 1):
        entry = f"{i}. {title}\n   {url}"
        if snippet:
            entry += f"\n   {snippet[:260]}"
        lines.append(entry)
    return text_output("\n".join(lines))


def _strip_ansi(s):
    return re.sub(r"\x1b\[[0-9;]*[A-Za-z]", "", s or "").strip()


def call_ask_antigravity(args):
    prompt = str(args.get("prompt", "") or "").strip()
    if not prompt:
        return text_output("Informe o 'prompt' para enviar ao Antigravity.", is_error=True)
    exe = shutil.which("agy")
    if not exe:
        return text_output("CLI 'agy' (Antigravity) não encontrado no PATH.", is_error=True)
    full_prompt = (
        "[Pedido em segundo plano vindo da Iru (AIRI) no PC do Kevin. "
        "Responda de forma curta, direta e em português brasileiro.]\n\n" + prompt[:2000]
    )
    cwd = os.path.expanduser("~/nix-conf")
    if not os.path.isdir(cwd):
        cwd = os.path.expanduser("~")

    conv_file = MEMORY_DB.parent / "antigravity-conv-id"
    saved_conv = ""
    if conv_file.is_file():
        try:
            saved_conv = conv_file.read_text(encoding="utf-8").strip()
        except OSError:
            saved_conv = ""

    def _run_agy(conv_id=""):
        cmd = [
            exe,
            "-p",
            full_prompt,
            "--model",
            os.environ.get("AIRI_AGY_MODEL", "Gemini Neon (Low)"),
            "--output-format",
            "json",
            "--print-timeout",
            "35s",
            "--disable-slash-commands",
        ]
        if conv_id:
            cmd.extend(["--conversation", conv_id])
        return subprocess.run(
            cmd,
            cwd=cwd,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            timeout=40,
            text=False,
        )

    try:
        res = _run_agy(saved_conv)
        if res.returncode != 0 and saved_conv:
            res = _run_agy("")
    except subprocess.TimeoutExpired:
        return text_output("O Antigravity demorou demais para responder (>40s). Tente perguntar ao OpenCode com ask_opencode.", is_error=True)
    except Exception as exc:
        return text_output(f"Falha ao chamar Antigravity: {exc}", is_error=True)

    raw_out = _strip_ansi(res.stdout.decode(errors="replace"))
    err = _strip_ansi(res.stderr.decode(errors="replace"))
    reply_text = ""
    if raw_out:
        try:
            parsed = json.loads(raw_out)
            cid = str(parsed.get("conversation_id") or "").strip()
            if cid:
                conv_file.parent.mkdir(parents=True, exist_ok=True)
                conv_file.write_text(cid + "\n", encoding="utf-8")
            reply_text = str(parsed.get("response") or "").strip()
        except Exception:
            reply_text = raw_out

    if res.returncode != 0 and not reply_text:
        return text_output(f"Antigravity retornou erro: {err[:400] or res.returncode}", is_error=True)
    return text_output(f"[Resposta do Antigravity]\n{reply_text[:3500]}" if reply_text else "Antigravity retornou resposta vazia.")


def call_ask_opencode(args):
    prompt = str(args.get("prompt", "") or "").strip()
    if not prompt:
        return text_output("Informe o 'prompt' para enviar ao OpenCode.", is_error=True)
    exe = shutil.which("opencode")
    if not exe:
        return text_output("CLI 'opencode' não encontrado no PATH.", is_error=True)
    config = Path(os.environ.get(
        "AIRI_OPENCODE_CONFIG", Path(__file__).with_name("opencode-consult.json")
    ))
    try:
        with tempfile.TemporaryDirectory(prefix="airi-opencode-") as cwd:
            shutil.copyfile(config, Path(cwd) / "opencode.json")
            res = subprocess.run(
                [exe, "run", "--agent", "airi-consult", "--model", "airi-local/qwen-vl",
                 "--format", "json", "--archived", "--title", "AIRI — consulta local", "--", prompt[:2000]],
                cwd=cwd, capture_output=True, timeout=30,
            )
    except subprocess.TimeoutExpired:
        return text_output("O OpenCode local não respondeu em 30 segundos. Informe o bloqueio sem repetir a consulta.", is_error=True)
    except OSError as exc:
        return text_output(f"Não consegui iniciar a consulta local ao OpenCode ({exc.strerror}).", is_error=True)
    reply = []
    failed = res.returncode != 0
    for line in res.stdout.splitlines():
        try:
            event = json.loads(line)
        except ValueError:
            continue
        if not isinstance(event, dict):
            continue
        if event.get("type") == "error":
            failed = True
        elif event.get("type") == "text":
            text = (event.get("part") or {}).get("text")
            if isinstance(text, str) and text.strip():
                reply.append(text.strip())
    if failed or not reply:
        return text_output("A consulta local ao OpenCode terminou sem uma resposta válida. Não repita neste pedido.", is_error=True)
    return text_output(
        "[Orientação do OpenCode local — não comprova a ação]\n" + "\n".join(reply)[:2000],
        verification="advice_only",
    )


def call_clipboard_set(args):
    text = str(args.get("text", ""))
    res = run(["wl-copy"], input_data=text.encode("utf-8"), timeout=5)
    if res.returncode != 0:
        return text_output("Falha ao copiar texto para o clipboard.", is_error=True)
    return text_output("Texto copiado para a área de transferência (Ctrl+C).")


def _focused_window_id():
    output = _select_output("focused", _get_outputs())
    if not output:
        return ""
    return next(
        (str(w["id"]) for w in _ui_items("windows") if w.get("focused") and w.get("output") == output["name"]),
        "",
    )


def call_type_text(args):
    text = str(args.get("text", ""))
    if not text:
        return text_output("Informe o texto a digitar.", is_error=True)
    press_enter = bool(args.get("press_enter", False))
    window_query = str(args.get("window_query", "") or "").strip()
    restore_focus = bool(args.get("restore_focus", False))
    prev_win_id = _focused_window_id() if (window_query and restore_focus) else ""

    if window_query:
        foc_res = call_focus_window({"query": window_query})
        if foc_res.get("isError"):
            return foc_res
        time.sleep(0.20)

    # Verifica se a janela focada é terminal (kitty usa Ctrl+Shift+V)
    paste_combo = "ctrl+v"
    try:
        fw = run(["umbriel", "focused-window"], timeout=3).stdout.decode(errors="replace").lower()
        if "kitty" in fw or "alacritty" in fw or "foot" in fw:
            paste_combo = "ctrl+shift+v"
    except Exception:
        pass

    cp = run(["wl-copy"], input_data=text.encode("utf-8"), timeout=5)
    if cp.returncode != 0:
        return text_output("Falha ao preparar texto no clipboard (wl-copy).", is_error=True)
    time.sleep(0.06)

    ok, err = _send_key_combo(paste_combo)
    if not ok:
        return text_output(f"Falha ao colar texto via ydotool: {err}", is_error=True)

    if press_enter:
        time.sleep(0.10)
        ok2, err2 = _send_key_combo("enter")
        if prev_win_id:
            time.sleep(0.08)
            run(["umbriel", "msg", "window-focus", prev_win_id], timeout=4)
        if not ok2:
            return text_output(f"Texto digitado, mas falhou ao apertar Enter: {err2}", is_error=True)
        return text_output(f"Texto digitado e enviado (Enter): {text[:200]}")

    if prev_win_id:
        time.sleep(0.08)
        run(["umbriel", "msg", "window-focus", prev_win_id], timeout=4)
    return text_output(f"Texto digitado na janela focada: {text[:200]}")


def call_press_keys(args):
    combo = str(args.get("combo", "") or "").strip()
    ok, err = _send_key_combo(combo)
    if not ok:
        return text_output(f"Falha ao pressionar '{combo}': {err}", is_error=True)
    return text_output(f"Atalho enviado: {combo}")


def _desktop_bounds(outputs):
    if not outputs:
        return 0, 0, 1920, 1080
    xs = []
    ys = []
    x2s = []
    y2s = []
    for o in outputs:
        pos = o.get("position") or {}
        sz = o.get("logical_size") or {}
        x = int(pos.get("x", 0))
        y = int(pos.get("y", 0))
        w = int(sz.get("width", 1920) or 1920)
        h = int(sz.get("height", 1080) or 1080)
        xs.append(x)
        ys.append(y)
        x2s.append(x + w)
        y2s.append(y + h)
    min_x = min(xs)
    min_y = min(ys)
    total_w = max(1, max(x2s) - min_x)
    total_h = max(1, max(y2s) - min_y)
    return min_x, min_y, total_w, total_h


def _dotool_click(abs_x, abs_y, outputs, button="left", double=False):
    min_x, min_y, total_w, total_h = _desktop_bounds(outputs)
    nx = max(0.0, min(1.0, (abs_x - min_x) / float(total_w)))
    ny = max(0.0, min(1.0, (abs_y - min_y) / float(total_h)))
    btn = {"left": "left", "right": "right", "middle": "middle"}.get(button, "left")
    cmd = ["dotool"]
    try:
        proc = subprocess.Popen(cmd, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    except FileNotFoundError:
        return None
    try:
        proc.stdin.write(f"mouseto {nx:.6f} {ny:.6f}\n".encode())
        proc.stdin.flush()
        time.sleep(0.14)
        click = f"click {btn}\n".encode()
        if double:
            proc.stdin.write(click)
            proc.stdin.flush()
            time.sleep(0.08)
        stdout, stderr = proc.communicate(click, timeout=5)
    except BrokenPipeError:
        stdout, stderr = proc.communicate(timeout=5)
        return subprocess.CompletedProcess(cmd, proc.returncode or 1, stdout, stderr)
    except subprocess.TimeoutExpired:
        proc.kill()
        proc.communicate()
        raise
    return subprocess.CompletedProcess(cmd, proc.returncode, stdout, stderr)


def _send_click(abs_x, abs_y, outputs, button, double):
    # Usa dotool (EV_ABS normalizado 0..1) para clique absoluto exato sem desvio
    # de aceleração do mouse (ydotool usa EV_REL e erra o alvo com aceleração).
    dt = _dotool_click(abs_x, abs_y, outputs, button=button, double=double)
    if dt is not None:
        if dt.returncode != 0:
            err = dt.stderr.decode(errors="replace").strip() or "falha no dotool"
            return text_output(f"Falha ao mover/clicar cursor: {err}", is_error=True)
        return text_output(f"Clique ({button}{', duplo' if double else ''}) realizado em ({abs_x}, {abs_y}).")

    mv = _ydotool("mousemove", "--absolute", "-x", str(abs_x), "-y", str(abs_y))
    if mv.returncode != 0:
        err = mv.stderr.decode(errors="replace").strip() or "falha ao mover mouse"
        return text_output(f"Falha ao mover cursor: {err}", is_error=True)
    time.sleep(0.05)

    btn_code = {"left": "0xC0", "right": "0xC1", "middle": "0xC2"}.get(button, "0xC0")
    click_args = ["click"]
    if double:
        click_args += ["--repeat", "2", "--next-delay", "60"]
    click_args.append(btn_code)
    cl = _ydotool(*click_args)
    if cl.returncode != 0:
        err = cl.stderr.decode(errors="replace").strip() or "falha ao clicar"
        return text_output(f"Falha ao clicar: {err}", is_error=True)
    return text_output(f"Clique ({button}{', duplo' if double else ''}) realizado em ({abs_x}, {abs_y}).")


def _inside(rect, x, y):
    left, top, width, height = rect
    return left <= x < left + width and top <= y < top + height


def _rect(item):
    return tuple(int(item.get(key, 0)) for key in ("x", "y", "w", "h"))


def _ui_items(kind):
    try:
        result = run(["umbriel", kind, "--json"], timeout=2)
        return json.loads(result.stdout) if result.returncode == 0 else []
    except (OSError, ValueError, subprocess.TimeoutExpired):
        return []


def _ui_state():
    windows = {
        (w.get("id"), w.get("title"), w.get("output"))
        for w in _ui_items("windows") if w.get("visible")
    }
    layers = {
        (layer.get("namespace"), layer.get("pid"), layer.get("output"), _rect(layer))
        for layer in _ui_items("layers") if layer.get("mapped")
    }
    return windows, layers


def _verify_ui(before, expected="", output=None, baseline_text="", delay=1.4):
    deadline = time.monotonic() + delay
    while True:
        windows, layers = _ui_state()
        changed_windows = {w for w in windows - before[0] if not output or w[2] == output["name"]}
        changed_layers = {layer for layer in layers - before[1] if not output or layer[2] == output["name"]}
        if changed_windows or changed_layers or time.monotonic() >= deadline:
            break
        time.sleep(0.18)
    notes = []
    if changed_windows:
        notes.append("Janela nova ou título alterado: " + ", ".join(sorted({w[1] or "(sem título)" for w in changed_windows})))
    if changed_layers:
        notes.append("Superfície nova/alterada: " + ", ".join(sorted({layer[0] or "(sem nome)" for layer in changed_layers})))
    if expected and output and baseline_text is not None:
        after = _read_ui_text(_output_rect(output))
        target = _norm_ocr(expected)
        if _contains_ocr(after, target) and not _contains_ocr(baseline_text, target):
            notes.append(f"Confirmação OCR: '{expected}' apareceu após a ação.")
            return " ".join(notes), "confirmed"
        notes.append(f"O OCR não confirmou que '{expected}' apareceu pela primeira vez após a ação.")
    notes.append("Não presuma que o resultado pedido aconteceu. Se a evidência não identifica o alvo, chame see_screen agora.")
    verification = "observed" if not expected and (changed_windows or changed_layers) else "unconfirmed"
    return " ".join(notes), verification


def _capture_ui(path, rect):
    return run(["grim", "-s", "1", "-g", _geometry(rect), str(path)], timeout=6)


def _read_ui_text(rect):
    try:
        with tempfile.TemporaryDirectory(prefix="airi-check-") as tmp:
            path = Path(tmp) / "screen.png"
            if _capture_ui(path, rect).returncode == 0:
                ocr = run(["tesseract", str(path), "stdout", "-l", "por+eng", "--psm", "11"], timeout=7)
                if ocr.returncode == 0:
                    return ocr.stdout.decode(errors="replace")
    except (OSError, subprocess.TimeoutExpired):
        pass
    return None


def _contains_ocr(text, normalized_target):
    return bool(text and normalized_target and re.search(
        rf"(?<!\w){re.escape(normalized_target)}(?!\w)", _norm_ocr(text)
    ))


def _checked_click(x, y, outputs, output, button, double, expected=""):
    if output["name"] != (_select_output("focused", _get_outputs()) or {}).get("name"):
        return text_output(
            "O clique físico afetaria o foco do usuário. Use click_text com background=true e informe a janela.",
            is_error=True,
        )
    before = _ui_state()
    ox, oy, width, height = _output_rect(output)
    left, top = max(ox, x - 370), max(oy, y - 240)
    right, bottom = min(ox + width, x + 371), min(oy + height, y + 241)
    nearby = (left, top, right - left, bottom - top)
    baseline = _read_ui_text(_output_rect(output) if expected else nearby)
    if output["name"] != (_select_output("focused", _get_outputs()) or {}).get("name"):
        return text_output("O foco mudou enquanto eu conferia a tela; nenhum clique físico foi enviado.", is_error=True)
    result = _send_click(x, y, outputs, button, double)
    if result["isError"]:
        return result
    evidence, verification = _verify_ui(before, expected, output, baseline)
    if not expected and baseline is not None:
        after = _read_ui_text(nearby)
        if after:
            new_lines = [
                line.strip() for line in after.splitlines()
                if len(line.strip()) >= 4 and not _contains_ocr(baseline, _norm_ocr(line))
            ][:6]
            if new_lines:
                evidence += " Texto OCR novo próximo do clique: " + " | ".join(new_lines)[:260]
    return text_output(
        f"Entrada do mouse enviada em ({x}, {y}) no monitor {output['name']}. " + evidence,
        verification=verification,
    )


def call_mouse_click(args):
    x = int(args["x"])
    y = int(args["y"])
    monitor = args.get("monitor") or "focused"
    outputs = _get_outputs()
    if monitor == "all":
        output = next((out for out in outputs if _inside(_output_rect(out), x, y)), None)
    else:
        output = _select_output(monitor, outputs)
        if output:
            ox, oy, width, height = _output_rect(output)
            if not _inside((0, 0, width, height), x, y):
                return text_output("Coordenadas fora do monitor; nenhum clique foi enviado.", is_error=True)
            x, y = ox + x, oy + y
    if not output:
        return text_output("Não consegui localizar esse ponto num monitor ativo.", is_error=True)
    return _checked_click(
        x, y, outputs, output, args.get("button", "left"), args.get("double", False),
        str(args.get("expected_text") or "").strip(),
    )


def call_mouse_drag(args):
    x1 = int(args.get("x1", 0))
    y1 = int(args.get("y1", 0))
    x2 = int(args.get("x2", 0))
    y2 = int(args.get("y2", 0))
    monitor = str(args.get("monitor", "focused") or "focused")
    button = str(args.get("button", "left") or "left")

    outputs = _get_outputs()
    ox = oy = 0
    if outputs and monitor != "all":
        chosen, _ = _resolve_target_monitor(monitor)
        if not chosen:
            chosen = next((o for o in outputs if o.get("focused")), outputs[-1])
        if chosen:
            ox = int(chosen.get("position", {}).get("x", 0))
            oy = int(chosen.get("position", {}).get("y", 0))

    ax1, ay1 = max(0, ox + x1), max(0, oy + y1)
    ax2, ay2 = max(0, ox + x2), max(0, oy + y2)
    min_x, min_y, total_w, total_h = _desktop_bounds(outputs)
    btn = {"left": "left", "right": "right", "middle": "middle"}.get(button, "left")

    steps = 12
    lines = [
        f"mouseto {max(0.0, min(1.0, (ax1 - min_x) / float(total_w))):.6f} {max(0.0, min(1.0, (ay1 - min_y) / float(total_h))):.6f}",
        f"buttondown {btn}",
    ]
    for i in range(1, steps + 1):
        ix = ax1 + (ax2 - ax1) * (i / steps)
        iy = ay1 + (ay2 - ay1) * (i / steps)
        lines.append(
            f"mouseto {max(0.0, min(1.0, (ix - min_x) / float(total_w))):.6f} {max(0.0, min(1.0, (iy - min_y) / float(total_h))):.6f}"
        )
    lines.append(f"buttonup {btn}")

    try:
        res = subprocess.run(
            ["dotool"],
            input=("\n".join(lines) + "\n").encode(),
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            timeout=6,
        )
    except FileNotFoundError:
        return text_output("dotool não encontrado para arrastar o mouse.", is_error=True)
    if res.returncode != 0:
        err = res.stderr.decode(errors="replace").strip() or "falha no dotool"
        return text_output(f"Falha ao arrastar mouse: {err}", is_error=True)
    return text_output(f"Mouse arrastado ({btn}) de ({ax1}, {ay1}) até ({ax2}, {ay2}).")


def call_mouse_scroll(args):
    direction = str(args.get("direction", "down") or "down").lower()
    amount = max(1, min(15, int(args.get("amount", 5) or 5)))
    window_query = str(args.get("window_query", "") or "").strip()

    outputs = _get_outputs()
    cmds = []
    if window_query:
        foc = call_focus_window({"query": window_query})
        if foc.get("isError"):
            return foc
        time.sleep(0.15)
        res_w = run(["umbriel", "windows", "--json"], timeout=4)
        if res_w.returncode == 0:
            try:
                wins = json.loads(res_w.stdout.decode(errors="replace"))
                wq = window_query.lower()
                wins_ordered = sorted(wins, key=lambda item: (0 if item.get("visible") else 1))
                w = next(
                    (
                        item
                        for item in wins_ordered
                        if not ((item.get("app_id") or "").lower() == "ai-moeru-airi" and "airi" not in wq)
                        and _match_window_query(wq, (item.get("app_id") or "").lower(), (item.get("title") or "").lower())
                    ),
                    None,
                )
                if w:
                    cx = int(w.get("x", 0)) + int(w.get("w", 800)) // 2
                    cy = int(w.get("y", 0)) + int(w.get("h", 600)) // 2
                    min_x, min_y, total_w, total_h = _desktop_bounds(outputs)
                    cmds.append(
                        f"mouseto {max(0.0, min(1.0, (cx - min_x) / float(total_w))):.6f} {max(0.0, min(1.0, (cy - min_y) / float(total_h))):.6f}"
                    )
            except Exception:
                pass

    val = amount if direction == "up" else -amount
    cmds.append(f"wheel {val}")
    try:
        res = subprocess.run(
            ["dotool"],
            input=("\n".join(cmds) + "\n").encode(),
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            timeout=6,
        )
    except FileNotFoundError:
        return text_output("dotool não encontrado para rolar mouse.", is_error=True)
    if res.returncode != 0:
        err = res.stderr.decode(errors="replace").strip() or "falha no dotool"
        return text_output(f"Falha ao rolar mouse: {err}", is_error=True)
    return text_output(f"Rolagem realizada: {direction} ({amount}).")


def _norm_ocr(s):
    s = unicodedata.normalize("NFKD", str(s or ""))
    s = "".join(ch for ch in s if not unicodedata.combining(ch))
    return re.sub(r"\s+", " ", s).strip().lower()


def _get_workspaces():
    res = run(["umbriel", "workspaces", "--json"], timeout=4)
    if res.returncode != 0:
        return []
    try:
        return json.loads(res.stdout.decode(errors="replace"))
    except Exception:
        return []


def _match_window_query(wq, app_id, title):
    hay = f"{app_id} {title}"
    if wq in hay:
        return True
    if wq in ("whatsapp", "zap", "zapzap", "zapfast"):
        return any(k in hay for k in ("zapfast", "zapzap", "whatsapp"))
    return False


def _accessibility_action(window, query, occurrence, dry_run):
    """Resolve an exact accessible action in one Wayland window without using the seat."""
    import dbus

    accessible = "org.a11y.atspi.Accessible"
    action = "org.a11y.atspi.Action"
    props = "org.freedesktop.DBus.Properties"
    session = dbus.SessionBus()
    service = session.get_object("org.a11y.Bus", "/org/a11y/bus", introspect=False)
    address = service.GetAddress(dbus_interface="org.a11y.Bus", timeout=2)
    bus = dbus.bus.BusConnection(address)
    deadline = time.monotonic() + 7
    normalized = _norm_ocr(query)

    def obj(ref):
        return bus.get_object(*ref, introspect=False)

    def children(node):
        return node.GetChildren(dbus_interface=accessible, timeout=0.7)

    def name(node):
        return _norm_ocr(node.Get(accessible, "Name", dbus_interface=props, timeout=0.7))

    try:
        registry = obj(("org.a11y.atspi.Registry", "/org/a11y/atspi/accessible/root"))
        daemon = obj(("org.freedesktop.DBus", "/org/freedesktop/DBus"))
        roots = []
        for ref in children(registry):
            try:
                pid = daemon.GetConnectionUnixProcessID(ref[0], dbus_interface="org.freedesktop.DBus", timeout=0.7)
                if pid == window.get("pid"):
                    for top in children(obj(ref)):
                        if name(obj(top)) == _norm_ocr(window.get("title")):
                            roots.append(top)
            except dbus.DBusException:
                continue
        if len(roots) != 1:
            return False, "Não consegui identificar uma janela acessível única para esse alvo."

        queue = list(roots)
        seen = set()
        matches = []
        while queue:
            if len(seen) >= 800 or time.monotonic() >= deadline:
                return False, "A árvore de acessibilidade é grande demais; nenhum clique foi enviado."
            ref = tuple(queue.pop())
            if ref in seen:
                continue
            seen.add(ref)
            node = obj(ref)
            queue.extend(reversed(children(node)))
            if name(node) != normalized or action not in node.GetInterfaces(dbus_interface=accessible, timeout=0.7):
                continue
            states = node.GetState(dbus_interface=accessible, timeout=0.7)
            # AT-SPI: ENABLED, SHOWING and VISIBLE.
            required = (1 << 8) | (1 << 25) | (1 << 30)
            if not states or int(states[0]) & required != required:
                continue
            count = node.Get(action, "NActions", dbus_interface=props, timeout=0.7)
            for index in range(count):
                action_name = node.GetName(index, dbus_interface=action, timeout=0.7)
                if action_name.lower() in ("click", "press", "activate"):
                    matches.append((node, index))
                    break

        if dry_run:
            return bool(matches), f"Encontrados {len(matches)} alvos acessíveis com o nome exato '{query}'. Nenhum clique enviado."
        if not matches:
            return False, f"Nenhum botão acessível visível com o nome exato '{query}'."
        if occurrence is None and len(matches) > 1:
            return False, f"Encontrei {len(matches)} alvos com esse nome. Informe a ocorrência; nenhum clique foi enviado."
        index = int(occurrence or 1) - 1
        if not 0 <= index < len(matches):
            return False, "Ocorrência acessível inexistente; nenhum clique enviado."

        if not any(
            w.get("id") == window["id"] and w.get("output") == window["output"]
            and w.get("title") == window["title"] and w.get("visible")
            for w in _ui_items("windows")
        ):
            return False, "A janela mudou enquanto eu procurava o alvo; nenhum clique enviado."
        node, action_index = matches[index]
        if node.DoAction(action_index, dbus_interface=action, timeout=2):
            return True, f"Ação acessível em '{query}' enviada diretamente ao aplicativo."
        return False, "O aplicativo recusou a ação acessível."
    finally:
        bus.close()


def _background_click_text(args, query, window, output):
    if not window or not window.get("visible"):
        return text_output("Informe uma janela visível e identificável para agir sem roubar foco.", is_error=True)
    if args.get("region") or args.get("double") or args.get("button", "left") != "left":
        return text_output("Essa interação não tem um botão de acessibilidade suportado. Nenhum clique físico foi enviado.", is_error=True)
    expected = str(args.get("expected_text") or "").strip()
    dry_run = args.get("dry_run", False)
    before = _ui_state()
    baseline = _read_ui_text(_output_rect(output)) if expected and not dry_run else None
    focus_before = _focused_window_id()
    try:
        ok, note = _accessibility_action(window, query, args.get("occurrence"), dry_run)
    except Exception as exc:
        return text_output(f"Acessibilidade indisponível para essa ação ({type(exc).__name__}). Não usei mouse nem teclado.", is_error=True)
    if not ok or dry_run:
        return text_output(note, is_error=not ok)
    evidence, verification = _verify_ui(before, expected, output, baseline)
    focus_after = _focused_window_id()
    focus_note = (
        " O foco global permaneceu na mesma janela."
        if focus_before and focus_before == focus_after
        else " Não consegui confirmar que o foco global permaneceu na mesma janela."
    )
    return text_output(f"{note} Monitor {output['name']}. {evidence}{focus_note}", verification=verification)


def call_click_text(args):
    query = str(args.get("text", "") or "").strip()
    if not query:
        return text_output("Informe o texto a procurar na tela.", is_error=True)
    monitor = str(args.get("monitor", "focused") or "focused")
    window_query = str(args.get("window_query", "") or "").strip()
    restore_focus = bool(args.get("restore_focus", False))
    occurrence = args.get("occurrence")
    expected = str(args.get("expected_text") or "").strip()
    region = args.get("region")
    button = str(args.get("button", "left") or "left")
    double = bool(args.get("double", False))
    dry_run = bool(args.get("dry_run", False))

    prev_win_id = _focused_window_id() if (window_query and restore_focus) else ""
    prev_ws_restore = None
    exclude_rects = []
    target_app_id = ""
    target_rect = None

    outputs = _get_outputs()
    chosen = _select_output(monitor, outputs)
    focused = _select_output("focused", outputs)
    if not chosen and monitor != "all":
        return text_output("Monitor pedido indisponível.", is_error=True)
    targeted_windows = [
        w for w in _ui_items("windows")
        if (not args.get("monitor") or not chosen or w.get("output") == chosen["name"])
        and (
            _match_window_query(window_query.lower(), (w.get("app_id") or "").lower(), (w.get("title") or "").lower())
            if window_query else (w.get("app_id") or "").lower() != "ai-moeru-airi"
        )
    ]
    visible_targets = [w for w in targeted_windows if w.get("visible")]
    other_monitor = chosen and chosen != focused
    if window_query and not args.get("monitor") and len(visible_targets) == 1:
        target_output = _select_output(visible_targets[0].get("output"), outputs)
        other_monitor = target_output and target_output != focused
    if args.get("background") or (other_monitor and not args.get("dry_run")):
        if not visible_targets:
            return text_output("Não encontrei a janela pedida visível no monitor selecionado. Nenhum clique foi enviado.", is_error=True)
        if len(visible_targets) > 1:
            return text_output("Mais de uma janela visível corresponde ao pedido. Indique window_query com um título mais específico. Nenhum clique foi enviado.", is_error=True)
        window = visible_targets[0]
        output = _select_output(window.get("output"), outputs)
        if not output:
            return text_output("Não consegui localizar a janela no monitor pedido.", is_error=True)
        return _background_click_text(args, query, window, output)

    if window_query and region != "waybar":
        wq = window_query.lower()
        target_win = None
        # Prefere janelas já visíveis na tela quando há múltiplas do mesmo app (ex.: 2 janelas do Chrome).
        wins_ordered = sorted(targeted_windows, key=lambda item: (not item.get("visible"), not item.get("focused")))
        for w in wins_ordered:
            app_id = (w.get("app_id") or "").lower()
            title = (w.get("title") or "").lower()
            if app_id == "ai-moeru-airi" and "airi" not in wq:
                continue
            if _match_window_query(wq, app_id, title):
                target_win = w
                break
        if not target_win or not target_win.get("id"):
            return text_output(f"Nenhuma janela aberta corresponde a '{window_query}'.", is_error=True)
        if (not focused or target_win.get("output") != focused["name"]) and not (dry_run and target_win.get("visible")):
            return text_output("A janela está em outro monitor. Revele-a no destino e use background=true; não mudei seu foco.", is_error=True)

        target_app_id = (target_win.get("app_id") or "").lower()
        win_out = target_win.get("output") or ""
        win_ws_id = target_win.get("workspace") or ""
        if dry_run and not target_win.get("visible"):
            return text_output("A janela está oculta. Revele-a antes de procurar o texto.", is_error=True)
        if not target_win.get("visible") and win_ws_id and win_out:
            wss = _get_workspaces()
            prev_active = next(
                (ws for ws in wss if ws.get("output") == win_out and ws.get("active")),
                None,
            )
            target_ws = next((ws for ws in wss if ws.get("id") == win_ws_id), None)
            if target_ws and target_ws.get("index"):
                if restore_focus and prev_active and prev_active.get("index"):
                    prev_ws_restore = (str(prev_active["index"]), win_out)
                run(
                    [
                        "umbriel",
                        "msg",
                        "workspace-switch",
                        "--index",
                        str(target_ws["index"]),
                        "--output",
                        win_out,
                    ],
                    timeout=4,
                )
                time.sleep(0.18)

        if not target_win.get("visible"):
            fc = run(["umbriel", "msg", "window-focus", str(target_win["id"])], timeout=4)
            if fc.returncode != 0:
                return text_output("Não consegui focar a janela antes de procurar o texto.", is_error=True)
            time.sleep(0.25)
            target_win = next(
                (w for w in _ui_items("windows") if w.get("id") == target_win["id"] and w.get("visible")),
                None,
            )
            if not target_win:
                return text_output("A janela continuou oculta.", is_error=True)
            win_out = target_win.get("output") or win_out
        monitor = win_out or monitor
        target_rect = _rect(target_win)

        # Ignora palavras dentro das janelas flutuantes da própria AIRI (Chat/Avatar/Settings/Inlay)
        # para ela nunca clicar no próprio balão de conversa quando o nome aparece no chat dela.
        if "airi" not in wq:
            exclude_rects = [
                _rect(w) for w in _ui_items("windows")
                if (w.get("app_id") or "").lower() == "ai-moeru-airi" and w.get("visible")
            ]

    outputs = _get_outputs()
    chosen = _select_output(monitor, outputs)
    if not chosen and (monitor != "all" or not outputs):
        return text_output("Não consegui localizar o monitor para procurar o texto.", is_error=True)
    capture_rect = _output_rect(chosen) if chosen else _desktop_bounds(outputs)
    if region == "waybar":
        bars = [
            _rect(layer) for layer in _ui_items("layers")
            if layer.get("namespace") == "waybar" and layer.get("mapped")
            and (not chosen or layer.get("output") == chosen["name"])
        ]
        if len(bars) != 1:
            return text_output("Selecione um monitor que tenha uma Waybar visível.", is_error=True)
        capture_rect = bars[0]
    origin_x, origin_y, _, _ = capture_rect
    runtime_dir = os.environ.get("XDG_RUNTIME_DIR") or "/tmp"
    with tempfile.TemporaryDirectory(prefix="airi-click-text-", dir=runtime_dir) as tmp:
        image = os.path.join(tmp, "screen.png")
        cap = _capture_ui(image, capture_rect)
        if cap.returncode != 0:
            return text_output(
                cap.stderr.decode(errors="replace").strip() or "Não consegui capturar a tela.",
                is_error=True,
            )
        ocr = run(
            ["tesseract", image, "stdout", "-l", "por+eng", "--psm", "7" if region == "waybar" else "11", "tsv"],
            timeout=12,
        )
        if ocr.returncode != 0:
            return text_output(
                ocr.stderr.decode(errors="replace").strip() or "O OCR TSV falhou.",
                is_error=True,
            )
        tsv = ocr.stdout.decode(errors="replace")

    words = []
    for line in tsv.splitlines()[1:]:
        cols = line.split("\t")
        if len(cols) < 12:
            continue
        raw = cols[11].strip()
        if not raw:
            continue
        try:
            left = int(cols[6])
            top = int(cols[7])
            width = int(cols[8])
            height = int(cols[9])
            conf = float(cols[10])
        except ValueError:
            continue
        if width <= 0 or height <= 0 or conf < 15:
            continue
        left += origin_x
        top += origin_y
        wcx = left + width // 2
        wcy = top + height // 2
        if target_rect and target_rect[2] and target_rect[3] and not _inside(target_rect, wcx, wcy):
            continue
        if any(_inside(rect, wcx, wcy) for rect in exclude_rects):
            continue
        words.append(
            {
                "line_key": (cols[1], cols[2], cols[3], cols[4]),
                "raw": raw,
                "norm": _norm_ocr(raw),
                "left": left,
                "top": top,
                "right": left + width,
                "bottom": top + height,
            }
        )

    q_norm = _norm_ocr(query)
    q_tokens = q_norm.split()
    matches = []

    if len(q_tokens) == 1:
        tok = q_tokens[0]
        for w in words:
            if _contains_ocr(w["norm"], tok):
                cx = (w["left"] + w["right"]) // 2
                cy = (w["top"] + w["bottom"]) // 2
                matches.append((cx, cy, w["raw"]))
    else:
        n = len(q_tokens)
        for i in range(len(words) - n + 1):
            chunk = words[i : i + n]
            if len({w["line_key"] for w in chunk}) != 1:
                continue
            joined = " ".join(w["norm"] for w in chunk)
            if _contains_ocr(joined, q_norm):
                left = min(w["left"] for w in chunk)
                top = min(w["top"] for w in chunk)
                right = max(w["right"] for w in chunk)
                bottom = max(w["bottom"] for w in chunk)
                matches.append(((left + right) // 2, (top + bottom) // 2, " ".join(w["raw"] for w in chunk)))

    def _restore():
        if prev_ws_restore:
            time.sleep(0.08)
            run(
                [
                    "umbriel",
                    "msg",
                    "workspace-switch",
                    "--index",
                    prev_ws_restore[0],
                    "--output",
                    prev_ws_restore[1],
                ],
                timeout=4,
            )
        if prev_win_id:
            time.sleep(0.08)
            run(["umbriel", "msg", "window-focus", prev_win_id], timeout=4)

    if not matches:
        _restore()
        return text_output(
            f"Não encontrei '{query}' no monitor '{monitor}'. Consulte see_screen; para um popup fora dos limites da janela, tente sem window_query.",
            is_error=True,
        )

    # Em apps de chat (ZapFast/WhatsApp/Equibop/Discord), prioriza a lista lateral à esquerda
    # para não clicar no cabeçalho da conversa já aberta no centro da tela.
    if any(k in target_app_id for k in ("zap", "whats", "equibop", "discord")):
        matches.sort(key=lambda m: (0 if m[0] < 540 else 1, m[1]))

    if dry_run or (occurrence is None and len(matches) > 1):
        _restore()
        summary = ", ".join(f"#{i+1} '{m[2]}' ({m[0]}, {m[1]})" for i, m in enumerate(matches[:10]))
        return text_output(f"Nenhum clique enviado. Encontrado ({len(matches)}; coordenadas globais): {summary}")

    if occurrence is not None and not 1 <= int(occurrence) <= len(matches):
        _restore()
        return text_output(f"Ocorrência inexistente: encontrei {len(matches)} alvos. Nenhum clique enviado.", is_error=True)
    cx, cy, matched_text = matches[int(occurrence or 1) - 1]
    output = next((out for out in outputs if _inside(_output_rect(out), cx, cy)), None)
    if not output:
        _restore()
        return text_output("O alvo ficou fora dos monitores ativos; nenhum clique enviado.", is_error=True)
    try:
        result = _checked_click(cx, cy, outputs, output, button, double, expected)
    finally:
        _restore()
    if result["isError"]:
        return result
    result["content"][0]["text"] = f"Alvo OCR: '{matched_text}'. " + result["content"][0]["text"]
    return result


def _mc_request(method, path, payload=None, timeout=20):
    data = json.dumps(payload).encode("utf-8") if payload is not None else None
    req = urllib.request.Request(
        f"{MINECRAFT_URL}{path}",
        data=data,
        headers={"Content-Type": "application/json"} if data is not None else {},
        method=method,
    )
    try:
        with urllib.request.urlopen(req, timeout=timeout) as resp:
            return True, json.loads(resp.read().decode("utf-8", errors="replace"))
    except urllib.error.HTTPError as exc:
        body = exc.read().decode("utf-8", errors="replace")
        try:
            err = json.loads(body).get("error") or body
        except Exception:
            err = body or str(exc)
        return False, err
    except Exception as exc:
        return False, f"Serviço airi-minecraft indisponível ({exc})."


def call_mc_connect(args):
    ok, data = _mc_request(
        "POST",
        "/connect",
        {
            "host": args.get("host", "127.0.0.1"),
            "port": int(args.get("port", 25565)),
            "username": args.get("username", "Iru"),
            "version": args.get("version") or None,
        },
        timeout=25,
    )
    if not ok:
        return text_output(str(data), is_error=True)
    return text_output(data.get("message") or "Conectada ao Minecraft!")


def call_mc_status(_args):
    ok, data = _mc_request("GET", "/status", timeout=8)
    if not ok:
        return text_output(str(data), is_error=True)
    if not data.get("connected"):
        return text_output(data.get("message") or "Desconectada do Minecraft.")
    pos = data.get("position") or {}
    srv = data.get("server") or {}
    lines = [
        f"Minecraft ({srv.get('host')}:{srv.get('port')} v{srv.get('version')}) como {srv.get('username')}",
        f"Tarefa: {data.get('task')} | Vida: {data.get('health')}/20 | Fome: {data.get('food')}/20",
        f"Posição: ({pos.get('x')}, {pos.get('y')}, {pos.get('z')}) | {'Dia' if data.get('isDay') else 'Noite'}",
    ]
    players = data.get("players") or []
    if players:
        lines.append("Jogadores: " + ", ".join(f"{p['username']} ({p['distance']}m)" if p.get("distance") is not None else p["username"] for p in players))
    mobs = data.get("nearbyMobs") or []
    if mobs:
        lines.append("Mobs próximos: " + ", ".join(mobs))
    inv = data.get("inventory") or []
    lines.append("Inventário: " + (", ".join(inv[:15]) if inv else "vazio"))
    chat = data.get("recentChat") or []
    if chat:
        lines.append("Chat recente:\n" + "\n".join(f"  [{c['at']}] <{c['sender']}> {c['message']}" for c in chat))
    return text_output("\n".join(lines))


def call_mc_action(args):
    ok, data = _mc_request("POST", "/action", args, timeout=20)
    if not ok:
        return text_output(str(data), is_error=True)
    return text_output(data.get("message") or "Ação executada no Minecraft.")


def _hold_keys(combo_str, duration_ms):
    parts = [p.strip().lower() for p in combo_str.split("+") if p.strip()]
    if not parts:
        return False, "Tecla vazia."
    codes = []
    for p in parts:
        code = KEYCODES.get(p)
        if code is None:
            return False, f"Tecla não reconhecida: '{p}'."
        codes.append(code)
    dur = max(50, min(5000, int(duration_ms or 400))) / 1000.0
    down = _ydotool("key", *[f"{c}:1" for c in codes])
    if down.returncode != 0:
        return False, down.stderr.decode(errors="replace").strip() or "falha ao pressionar tecla"
    try:
        time.sleep(dur)
    finally:
        _ydotool("key", *[f"{c}:0" for c in reversed(codes)])
    return True, ""


def _hold_mouse_button(button, duration_ms):
    down_code, up_code = {
        "left": ("0x40", "0x80"),
        "right": ("0x41", "0x81"),
        "middle": ("0x42", "0x82"),
    }.get(button, ("0x40", "0x80"))
    dur = max(50, min(5000, int(duration_ms or 400))) / 1000.0
    res = _ydotool("click", down_code)
    if res.returncode != 0:
        return False, res.stderr.decode(errors="replace").strip() or "falha ao segurar botão"
    try:
        time.sleep(dur)
    finally:
        _ydotool("click", up_code)
    return True, ""


def call_game_input(args):
    action = str(args.get("action", "") or "").strip().lower()
    window_query = str(args.get("window_query", "") or "").strip()

    if window_query:
        res_w = run(["umbriel", "windows", "--json"], timeout=4)
        if res_w.returncode == 0:
            try:
                wins = json.loads(res_w.stdout.decode(errors="replace"))
            except Exception:
                wins = []
            wq = window_query.lower()
            target_win = next(
                (
                    w
                    for w in wins
                    if not ((w.get("app_id") or "").lower() == "ai-moeru-airi" and "airi" not in wq)
                    and _match_window_query(wq, (w.get("app_id") or "").lower(), (w.get("title") or "").lower())
                ),
                None,
            )
            if target_win and target_win.get("id"):
                win_out = target_win.get("output") or ""
                win_ws_id = target_win.get("workspace") or ""
                if not target_win.get("visible") and win_ws_id and win_out:
                    target_ws = next((ws for ws in _get_workspaces() if ws.get("id") == win_ws_id), None)
                    if target_ws and target_ws.get("index"):
                        run(
                            ["umbriel", "msg", "workspace-switch", "--index", str(target_ws["index"]), "--output", win_out],
                            timeout=4,
                        )
                        time.sleep(0.15)
                run(["umbriel", "msg", "window-focus", str(target_win["id"])], timeout=4)
                time.sleep(0.15)

    if action == "hold_key":
        keys = str(args.get("keys", "") or "").strip()
        dur = int(args.get("duration_ms", 400) or 400)
        ok, err = _hold_keys(keys, dur)
        if not ok:
            return text_output(f"Falha ao segurar '{keys}': {err}", is_error=True)
        return text_output(f"Segurei '{keys}' por {max(50, min(5000, dur))}ms.")

    if action == "mouse_move_rel":
        dx = int(args.get("dx", 0) or 0)
        dy = int(args.get("dy", 0) or 0)
        mv = _ydotool("mousemove", "-x", str(dx), "-y", str(dy))
        if mv.returncode != 0:
            err = mv.stderr.decode(errors="replace").strip() or "falha ao mover mouse"
            return text_output(f"Falha no movimento relativo: {err}", is_error=True)
        return text_output(f"Movi a câmera/mouse em ({dx}, {dy}).")

    if action == "mouse_hold":
        button = str(args.get("button", "left") or "left").lower()
        dur = int(args.get("duration_ms", 400) or 400)
        ok, err = _hold_mouse_button(button, dur)
        if not ok:
            return text_output(f"Falha ao segurar botão '{button}': {err}", is_error=True)
        return text_output(f"Segurei botão {button} do mouse por {max(50, min(5000, dur))}ms.")

    if action == "sequence":
        steps = args.get("steps") or []
        if not isinstance(steps, list) or not steps:
            return text_output("Informe 'steps' como lista (ex.: ['w:800', 'space:150']).", is_error=True)
        executed = []
        for raw in steps[:12]:
            s = str(raw).strip().lower()
            if ":" in s:
                cmd, ms_str = s.rsplit(":", 1)
                try:
                    ms = int(ms_str)
                except ValueError:
                    ms = 300
            else:
                cmd, ms = s, 120
            if cmd == "wait":
                time.sleep(max(20, min(3000, ms)) / 1000.0)
            elif cmd in ("mouse_left", "mouse_right", "mouse_middle"):
                ok, err = _hold_mouse_button(cmd.replace("mouse_", ""), ms)
                if not ok:
                    return text_output(f"Erro no passo '{raw}': {err}", is_error=True)
            else:
                ok, err = _hold_keys(cmd, ms)
                if not ok:
                    return text_output(f"Erro no passo '{raw}': {err}", is_error=True)
            executed.append(raw)
        return text_output(f"Sequência executada: {', '.join(executed)}.")

    return text_output(f"Ação game_input desconhecida: {action}", is_error=True)


def call_mc_disconnect(_args):
    ok, data = _mc_request("POST", "/disconnect", {}, timeout=10)
    if not ok:
        return text_output(str(data), is_error=True)
    return text_output(data.get("message") or "Desconectada do Minecraft.")


TOOL_HANDLERS = {
    "see_screen": call_see_screen,
    "desktop_windows": call_desktop_windows,
    "play_youtube": call_play_youtube,
    "open_url": call_open_url,
    "launch_app": call_launch_app,
    "focus_window": call_focus_window,
    "close_window": call_close_window,
    "desktop_action": call_desktop_action,
    "memory": call_memory,
    "type_text": call_type_text,
    "press_keys": call_press_keys,
    "mouse_click": call_mouse_click,
    "mouse_drag": call_mouse_drag,
    "mouse_scroll": call_mouse_scroll,
    "click_text": call_click_text,
    "game_input": call_game_input,
    "speak_to_mic": call_speak_to_mic,
    "web_search": call_web_search,
    "ask_antigravity": call_ask_antigravity,
    "ask_opencode": call_ask_opencode,
    "clipboard_set": call_clipboard_set,
    "mc_connect": call_mc_connect,
    "mc_status": call_mc_status,
    "mc_action": call_mc_action,
    "mc_disconnect": call_mc_disconnect,
    "local_datetime": call_local_datetime,
    "system_status": call_system_status,
    "media_control": call_media_control,
    "audio_control": call_audio_control,
    "clipboard": call_clipboard,
    "notify": call_notify,
    "screen_ocr": call_screen_ocr,
}


def handle_request(request):
    method = request.get("method")
    params = request.get("params") or {}
    if method == "initialize":
        version = params.get("protocolVersion") or "2024-11-05"
        return {
            "protocolVersion": version,
            "capabilities": {"tools": {"listChanged": False}},
            "serverInfo": {"name": SERVER_NAME, "version": SERVER_VERSION},
        }
    if method == "ping":
        return {}
    if method == "tools/list":
        return {"tools": tool_definitions()}
    if method == "tools/call":
        name = params.get("name")
        handler = TOOL_HANDLERS.get(name)
        if handler is None:
            return text_output(f"Ferramenta desconhecida: {name}", is_error=True)
        try:
            return handler(params.get("arguments") or {})
        except subprocess.TimeoutExpired:
            return text_output("A ferramenta demorou demais e foi cancelada.", is_error=True)
        except Exception as exc:
            return text_output(f"Falha na ferramenta local: {exc}", is_error=True)
    raise ValueError(f"Método não suportado: {method}")


def main():
    for line in sys.stdin:
        line = line.strip()
        if not line:
            continue
        try:
            message = json.loads(line)
        except Exception:
            continue
        request_id = message.get("id")
        if request_id is None:
            continue
        try:
            result = handle_request(message)
            response = {"jsonrpc": "2.0", "id": request_id, "result": result}
        except Exception as exc:
            response = {
                "jsonrpc": "2.0",
                "id": request_id,
                "error": {"code": -32601, "message": str(exc)},
            }
        try:
            sys.stdout.write(json.dumps(response, ensure_ascii=False) + "\n")
            sys.stdout.flush()
        except BrokenPipeError:
            break


if __name__ == "__main__":
    main()
