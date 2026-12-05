# Les tests et le lint veulent un bash >= 4.2 en tête du PATH (macOS : brew install bash bats-core shellcheck).
SHELL := /bin/bash
BASH_DIR := $(shell for d in /opt/homebrew/bin /usr/local/bin; do if [ -x $$d/bash ]; then echo $$d; break; fi; done)
export PATH := $(if $(BASH_DIR),$(BASH_DIR):,)$(PATH)

.PHONY: check lint test coverage demo demo-v2 gif
check: lint test

lint:
	shellcheck -x -s bash bin/devq bin/devqd bin/devq-timeout test/fake-agent lib/*.sh lib/*/*.sh share/i18n/*.sh

test:
	@bash -c '(( BASH_VERSINFO[0] > 4 || (BASH_VERSINFO[0] == 4 && BASH_VERSINFO[1] >= 2) ))' || { echo "bash >= 4.2 requis dans le PATH"; exit 1; }
	bats test

# Couverture e2e : chaque commande, sous-commande, option et réglage du .env doit être exercé par un test.
coverage:
	@rm -f .coverage.trace
	DEVQ_COVERAGE=$(CURDIR)/.coverage.trace bats test
	python3 test/coverage .coverage.trace

# Vidéo de présentation (vhs) : demo/devq-presentation.mp4
demo:
	demo/record.sh

# Même présentation, commentée en français (voix macOS « Thomas ») : demo/devq-presentation-v2.mp4
demo-v2:
	python3 demo/v2/build.py

# GIF du README (tableau de bord et ses touches) : demo/devq-features.gif
gif:
	demo/record-gif.sh
