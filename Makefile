# Makefile for ProtectorV0 project

.PHONY: build clean test deploy-anvil deploy-sepolia deploy-base test-reader install help deploy-aave-reader deploy-uniswap-reader deploy-readers

# Variables
PRIVATE_KEY ?= 0xac0974bec39a17e36ba4a6b4d238ff944bacb478cbed5efcae784d7bf4f2ff80  # Default anvil key
ANVIL_ADDRESS = 0xf39Fd6e51aad88F6F4ce6aB8827279cffFb92266

help: ## Show help
	@echo "Available commands:"
	@grep -E '^[a-zA-Z_-]+:.*?## .*$$' $(MAKEFILE_LIST) | sort | awk 'BEGIN {FS = ":.*?## "}; {printf "\033[36m%-20s\033[0m %s\n", $$1, $$2}'

install: ## Install dependencies
	@echo "📦 Installing dependencies..."
	git submodule update --init --recursive
	forge install

build: ## Compile contracts
	@echo "🔨 Compiling contracts..."
	forge build

clean: ## Clean build artifacts
	@echo "🧹 Cleaning..."
	forge clean
	rm -rf deployments/

test: ## Run tests
	@echo "🧪 Running tests..."
	forge test -vvv

setup-env: ## Create .env from example
	@if [ ! -f .env ]; then \
		echo "📝 Creating .env file..."; \
		cp .env.example .env; \
		echo "✅ Copy .env.example to .env and configure variables"; \
	else \
		echo "❌ .env file already exists"; \
	fi

start-anvil: ## Start local Anvil network
	@echo "🔨 Starting local Anvil network..."
	anvil --host 0.0.0.0 --port 8545

deploy-anvil: ## Deploy to local Anvil network
	@echo "🚀 Deploying to Anvil..."
	@make build
	@export PRIVATE_KEY=$(PRIVATE_KEY) && \
	export PILOT_ADDRESS=$(ANVIL_ADDRESS) && \
	export PLATFORM_ADDRESS=$(ANVIL_ADDRESS) && \
	./deploy.sh anvil

deploy-sepolia: ## Deploy to Base Sepolia
	@echo "🚀 Deploying to Base Sepolia..."
	@make build
	@if [ -f .env ]; then \
		./deploy.sh base-sepolia; \
	else \
		echo "❌ .env file not found. Run 'make setup-env'"; \
	fi

deploy-base: ## Deploy to Base Mainnet
	@echo "🚀 Deploying to Base Mainnet..."
	@make build
	@if [ -f .env ]; then \
		./deploy.sh base; \
	else \
		echo "❌ .env file not found. Run 'make setup-env'"; \
	fi

deploy-base-verify: ## Deploy to Base Mainnet with verification
	@echo "🚀 Deploying to Base Mainnet with verification..."
	@make build
	@if [ -f .env ]; then \
		./deploy.sh base verify; \
	else \
		echo "❌ .env file not found. Run 'make setup-env'"; \
	fi

test-deployment: ## Test already deployed contract
	@echo "🔍 Testing deployment..."
	@if [ -z "$(PROTECTOR_ADDRESS)" ]; then \
		echo "❌ Set PROTECTOR_ADDRESS"; \
		echo "Example: make test-deployment PROTECTOR_ADDRESS=0x..."; \
	else \
		export PROTECTOR_ADDRESS=$(PROTECTOR_ADDRESS) && \
		forge script script/TestDeployment.s.sol:TestDeployment --rpc-url $(RPC_URL) -vvv; \
	fi

test-reader-balance: ## Test getTotalBalanceExplained
	@echo "🔍 Testing getTotalBalanceExplained..."
	@make build
	@if [ -z "$(RPC_URL)" ]; then \
		echo "❌ Set RPC_URL"; \
		echo "Example: make test-reader-balance RPC_URL=http://localhost:8545"; \
	else \
		forge script script/interactions/InteractionsReader.s.sol:GetTotalBalanceExplained --rpc-url $(RPC_URL) -vvv; \
	fi

test-reader-tokens: ## Test token-related methods
	@echo "🔍 Testing token methods..."
	@make build
	@if [ -z "$(RPC_URL)" ]; then \
		echo "❌ Set RPC_URL"; \
		echo "Example: make test-reader-tokens RPC_URL=http://localhost:8545"; \
	else \
		forge script script/interactions/InteractionsReader.s.sol:GetTokenFeed --rpc-url $(RPC_URL) -vvv; \
		forge script script/interactions/InteractionsReader.s.sol:CheckIsUsdFeed --rpc-url $(RPC_URL) -vvv; \
		forge script script/interactions/InteractionsReader.s.sol:IsAllowedToken --rpc-url $(RPC_URL) -vvv; \
		forge script script/interactions/InteractionsReader.s.sol:GetTokenPriceByToken --rpc-url $(RPC_URL) -vvv; \
	fi

test-reader-uniswap: ## Test Uniswap V3 methods
	@echo "🔍 Testing Uniswap V3 methods..."
	@make build
	@if [ -z "$(RPC_URL)" ]; then \
		echo "❌ Set RPC_URL"; \
		echo "Example: make test-reader-uniswap RPC_URL=http://localhost:8545"; \
	else \
		forge script script/interactions/InteractionsReader.s.sol:GetAmountByTokenId --rpc-url $(RPC_URL) -vvv; \
		forge script script/interactions/InteractionsReader.s.sol:CalculateFees --rpc-url $(RPC_URL) -vvv; \
	fi

test-reader-aave: ## Test Aave methods
	@echo "🔍 Testing Aave methods..."
	@make build
	@if [ -z "$(RPC_URL)" ]; then \
		echo "❌ Set RPC_URL"; \
		echo "Example: make test-reader-aave RPC_URL=http://localhost:8545"; \
	else \
		forge script script/interactions/InteractionsReader.s.sol:GetATokens --rpc-url $(RPC_URL) -vvv; \
	fi

test-reader-price: ## Test token price methods
	@echo "🔍 Testing token price methods..."
	@make build
	@if [ -z "$(RPC_URL)" ]; then \
		echo "❌ Set RPC_URL"; \
		echo "Example: make test-reader-price RPC_URL=http://localhost:8545"; \
	else \
		forge script script/interactions/InteractionsReader.s.sol:GetTokenPriceByToken --rpc-url $(RPC_URL) -vvv; \
	fi

format: ## Format code
	@echo "💄 Formatting code..."
	forge fmt

lint: ## Check code with static analysis
	@echo "🔍 Static analysis..."
	forge build --extra-output-files evm.methodIdentifiers

gas-report: ## Generate gas report
	@echo "⛽ Generating gas report..."
	forge test --gas-report

size-report: ## Contract sizes
	@echo "📊 Contract sizes..."
	forge build --sizes

init-project: ## Initialize new project
	@echo "🏗️ Initializing project..."
	@make install
	@make setup-env
	@make build
	@echo "✅ Project ready to work!"

quick-deploy: ## Quick deploy to Anvil for testing
	@echo "⚡ Quick deploy for testing..."
	@make start-anvil &
	@sleep 3
	@make deploy-anvil

node_modules: ## (If exists) install npm dependencies
	@if [ -f package.json ]; then \
		echo "📦 Installing npm dependencies..."; \
		npm install; \
	fi

# Show project status
status: ## Show project status
	@echo "📋 Project status:"
	@echo "Git status:"
	@git status --porcelain || echo "Not a git repository"
	@echo ""
	@echo "Configuration files:"
	@[ -f .env ] && echo "✅ .env file exists" || echo "❌ .env file missing"
	@[ -f foundry.toml ] && echo "✅ foundry.toml exists" || echo "❌ foundry.toml missing"
	@echo ""
	@echo "Dependencies:"
	@[ -d lib/forge-std ] && echo "✅ forge-std installed" || echo "❌ forge-std not installed"
	@[ -d lib/openzeppelin-contracts ] && echo "✅ openzeppelin installed" || echo "❌ openzeppelin not installed" 

coverage-report :; forge coverage --report debug --ir-minimum > coverage-report.txt

coverage-summary :; forge coverage --report summary --ir-minimum

scope :; tree ./src/ | sed 's/└/#/g; s/──/--/g; s/├/#/g; s/│ /|/g; s/│/|/g'

scopefile :; @tree ./src/ | sed 's/└/#/g' | awk -F '── ' '!/\.sol$$/ { path[int((length($$0) - length($$2))/2)] = $$2; next } { p = "src"; for(i=2; i<=int((length($$0) - length($$2))/2); i++) if (path[i] != "") p = p "/" path[i]; print p "/" $$2; }' > scope.txt

slither :; slither . --config-file slither.config.json 

slither-report :; slither . --config-file slither.config.json > slither-report.txt 2>&1

aderyn :; aderyn .

# Deploy Protocol Readers
deploy-aave-reader: ## Deploy AaveReader
	@echo "🚀 Deploying AaveReader..."
	@make build
	@if [ -f .env ]; then \
		forge script script/deploys/DeployAaveReader.s.sol:DeployAaveReader --rpc-url $(RPC_URL) --broadcast --verify --etherscan-api-key $(ETHERSCAN_API_KEY); \
	else \
		echo "❌ .env file not found. Run 'make setup-env'"; \
	fi

deploy-uniswap-reader: ## Deploy UniswapReader
	@echo "🚀 Deploying UniswapReader..."
	@make build
	@if [ -f .env ]; then \
		forge script script/deploys/DeployUniswapReader.s.sol:DeployUniswapReader --rpc-url $(RPC_URL) --broadcast --verify --etherscan-api-key $(ETHERSCAN_API_KEY); \
	else \
		echo "❌ .env file not found. Run 'make setup-env'"; \
	fi

deploy-readers: ## Deploy both AaveReader and UniswapReader
	@echo "🚀 Deploying Protocol Readers..."
	@make build
	@if [ -f .env ]; then \
		forge script script/deploys/DeployReaders.s.sol:DeployReaders --rpc-url $(RPC_URL) --broadcast --verify --etherscan-api-key $(ETHERSCAN_API_KEY); \
	else \
		echo "❌ .env file not found. Run 'make setup-env'"; \
	fi

deploy-readers-anvil: ## Deploy readers to local Anvil
	@echo "🚀 Deploying readers to Anvil..."
	@make build
	@export PRIVATE_KEY=$(PRIVATE_KEY) && \
	export RPC_URL=http://localhost:8545 && \
	forge script script/deploys/DeployReaders.s.sol:DeployReaders --rpc-url http://localhost:8545 --broadcast

# Deploy with verification for specific networks
deploy-aave-reader-base: ## Deploy AaveReader to Base with verification
	@echo "🚀 Deploying AaveReader to Base..."
	@make build
	@if [ -f .env ]; then \
		forge script script/deploys/DeployAaveReader.s.sol:DeployAaveReader --rpc-url $(RPC_URL_BASE) --broadcast --verify --etherscan-api-key $(BASESCAN_API_KEY); \
	else \
		echo "❌ .env file not found. Run 'make setup-env'"; \
	fi

deploy-aave-reader-arbitrum: ## Deploy AaveReader to Arbitrum with verification
	@echo "🚀 Deploying AaveReader to Arbitrum..."
	@make build
	@if [ -f .env ]; then \
		forge script script/deploys/DeployAaveReader.s.sol:DeployAaveReader --rpc-url $(RPC_URL_ARBITRUM) --broadcast --verify --etherscan-api-key $(ARBISCAN_API_KEY); \
	else \
		echo "❌ .env file not found. Run 'make setup-env'"; \
	fi

deploy-uniswap-reader-base: ## Deploy UniswapReader to Base with verification
	@echo "🚀 Deploying UniswapReader to Base..."
	@make build
	@if [ -f .env ]; then \
		forge script script/deploys/DeployUniswapReader.s.sol:DeployUniswapReader --rpc-url $(RPC_URL_BASE) --broadcast --verify --etherscan-api-key $(BASESCAN_API_KEY); \
	else \
		echo "❌ .env file not found. Run 'make setup-env'"; \
	fi

deploy-uniswap-reader-arbitrum: ## Deploy UniswapReader to Arbitrum with verification
	@echo "🚀 Deploying UniswapReader to Arbitrum..."
	@make build
	@if [ -f .env ]; then \
		forge script script/deploys/DeployUniswapReader.s.sol:DeployUniswapReader --rpc-url $(RPC_URL_ARBITRUM) --broadcast --verify --etherscan-api-key $(ARBISCAN_API_KEY); \
	else \
		echo "❌ .env file not found. Run 'make setup-env'"; \
	fi