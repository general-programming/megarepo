{{ saltenv }}:
  '*':
    - common
    - schedule
    - auto_updates
    - admin_user
    - firewalld
    - consul
    - install_docker
