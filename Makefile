.PHONY: init infra ansible platform projects ssl wait deploy destroy ssh psql

TF_DIR=infra/terraform
ANSIBLE_DIR=ansible

# Ansible itself triggers this warning.
export PYTHONWARNINGS=ignore:DSA is deprecated

init:
	cd $(TF_DIR) && terraform init -backend-config=../state.hcl

infra:
	cd $(TF_DIR) && terraform apply -auto-approve

wait:
	@echo "Waiting for SSH to become available..."
	@IP=$$(cd $(TF_DIR) && terraform output -raw droplet_ip); \
	USERNAME=$$(cd $(TF_DIR) && terraform output -raw ssh_user); \
	until bash -c "ssh -o StrictHostKeyChecking=no -o ConnectTimeout=5 $$USERNAME@$$IP exit"; do \
		sleep 2; \
	done
	@echo "SSH is ready!"

ansible:
	cd $(ANSIBLE_DIR) && ansible-playbook --ask-vault-pass $(if $(TAGS),--tags $(TAGS),) pg.yaml

platform:
	cd $(ANSIBLE_DIR) && ansible-playbook --ask-vault-pass --tags platform pg.yaml

projects:
	cd $(ANSIBLE_DIR) && ansible-playbook --ask-vault-pass --tags projects pg.yaml

add-project:
	@test -n "$(DB)" || (echo "Usage: make add-project DB=<name>"; exit 1)
	cd $(ANSIBLE_DIR) && ansible-playbook --ask-vault-pass --tags projects -e "project_filter=$(DB)" pg.yaml

ssl:
	cd $(ANSIBLE_DIR) && ansible-playbook --ask-vault-pass --tags ssl pg.yaml

deploy: infra wait ansible

destroy:
	cd $(TF_DIR) && terraform destroy -auto-approve

ssh:
	@SSH_CMD=$$(cd $(TF_DIR) && terraform output -raw ssh_command); \
	bash -c "$$SSH_CMD"

psql:
	@test -n "$(DB)" || (echo "Usage: make psql DB=<dbname>"; exit 1)
	@IP=$$(cd $(TF_DIR) && terraform output -raw droplet_ip); \
	psql -h $$IP -p 6432 -U $(DB)_user $(DB)
