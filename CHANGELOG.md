# Changelog

## [0.1.1](https://github.com/vtinev/pocket-herdr/compare/v0.1.0...v0.1.1) (2026-12-09)


### Fixes

* **machines:** keep the auth segment labels on one line ([fcd6526](https://github.com/vtinev/pocket-herdr/commit/fcd6526059fc38b1225834316626f8374c7e73aa))
* **machines:** reject http:// and ports in the address field ([1c94905](https://github.com/vtinev/pocket-herdr/commit/1c94905aff746fecdb562137d01f3d766f76f120))
* **ssh:** declare INTERNET so the release app can open sockets ([9bbf32f](https://github.com/vtinev/pocket-herdr/commit/9bbf32f3c9b84186a0b074ec0975c73a19f59f55))

## 0.1.0 (2026-12-09)


### Features

* **agents:** derive agents from herdr-core terminals ([0ce5501](https://github.com/vtinev/pocket-herdr/commit/0ce55015d405cafbf121d658eadc475edfae8ca8))
* **agents:** parse prompts and answer them only when unchanged ([f2a1890](https://github.com/vtinev/pocket-herdr/commit/f2a1890e03e38dac1c87403ac7ed77d5cc46eb38))
* **board:** show every agent in one sortable home list ([61b8474](https://github.com/vtinev/pocket-herdr/commit/61b8474818b2ba3fc1087a544e04e6e4ee818994))
* **chat:** show claude and codex agents as native chats ([29d6473](https://github.com/vtinev/pocket-herdr/commit/29d647306b2ca57ebbab00360ee70fa230b859c8))
* **claude:** map claude code session logs to chat events ([cdd0604](https://github.com/vtinev/pocket-herdr/commit/cdd06044aeb0111bc0f50449873ed114cfa49497))
* **codex:** map codex rollouts to chat events and page chats with ChatSource ([7efa657](https://github.com/vtinev/pocket-herdr/commit/7efa657e668387daf7274c44465ceba2fddd45f5))
* **hc:** add herdr-core socket client with events ([a6595aa](https://github.com/vtinev/pocket-herdr/commit/a6595aa7f244ab9eab80f44da28c386c508813ea))
* **machines:** add, test and save machines ([5433292](https://github.com/vtinev/pocket-herdr/commit/5433292648f2564cabbbd27e83a36144d456bea7))
* **pocketd:** serve agents and chat streams to the phone ([612221b](https://github.com/vtinev/pocket-herdr/commit/612221b5f41f138f6403a8b9e0ae7d79f3c548bc))
* **ssh:** link to machines and install pocketd from the apk ([e4c325b](https://github.com/vtinev/pocket-herdr/commit/e4c325bf200b0d8b8e8797949c73fa25c87124ad))


### Fixes

* **board:** guard every approval, share one answer guard, reconnect dropped links ([f6f03dd](https://github.com/vtinev/pocket-herdr/commit/f6f03ddb587bfb1562274af6868ce6b88e777e36))
* **pocketd:** answer each prompt once and push the prompt that is really there ([ad2ad60](https://github.com/vtinev/pocket-herdr/commit/ad2ad60fd2cb92991eace1561b716e091f028e3b))
